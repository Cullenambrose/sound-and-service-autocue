"""Pure, bounded whole-set planning over caller-supplied exact file records."""
from bisect import bisect_right
from collections import Counter, defaultdict
from collections.abc import Mapping
from dataclasses import dataclass, replace
from fractions import Fraction
import json
import math
from random import Random
from time import perf_counter

from library.matcher import MatchConfig, extract_version_tags, rank_candidates

from .inputs import song_identity
from .phase import select_phase
from .scoring import _energy, HARMONIZE_FIELDS, SetlistSettings, score_candidate_with_terms, transition_match
from .types import SetlistContext


PLANNER_VERSION = "1.2"
MAX_TRACKS = 60
MAX_INPUT_TRACKS = 10_000
MAX_TARGET_MINUTES = 1440
MAX_TOLERANCE_MINUTES = 1440
MAX_CANDIDATES = 120
BEAM_WIDTH = 128
MAX_EXPANSIONS = 200_000
MAX_ALTERNATIVES = 3
MAX_PHASES = 12
PHASES = {"ceremony", "cocktail", "dinner", "first_dance", "open_dancing", "generic"}


def _number(value):
    if type(value) not in (int, float):
        return False
    try:
        return math.isfinite(value)
    except OverflowError:
        return False


def _file_id(value):
    return (type(value) is int or
            (type(value) is str and bool(value.strip())))


def _id_key(value):
    return json.dumps(value, ensure_ascii=False)


def validate_policy(policy):
    """Validate a strict policy and return an independent, default-filled dict.

    Invalid shape/types/ranges raise ValueError; valid but unsatisfiable constraints
    are diagnosed by plan_set instead. IDs are exact, non-boolean integers or
    nonblank strings; integer 1 and string "1" are different files.
    """
    allowed = {
        "target_minutes", "tolerance_minutes", "max_tracks", "bpm_min", "bpm_max",
        "clean_only", "must_include", "exclude", "pinned", "energy_target", "phases", "use_feedback",
    } | HARMONIZE_FIELDS
    if not isinstance(policy, dict) or set(policy) - allowed:
        raise ValueError("policy must be a dict containing only supported fields")
    for field in ("target_minutes", "tolerance_minutes", "max_tracks"):
        if field not in policy:
            raise ValueError(f"{field} is required")
    SetlistSettings.from_policy(policy)
    result = dict(policy)
    for field, minimum, maximum in (
        ("target_minutes", 0, MAX_TARGET_MINUTES),
        ("tolerance_minutes", 0, MAX_TOLERANCE_MINUTES),
        ("bpm_min", 0, 1000), ("bpm_max", 0, 1000),
        ("energy_target", 0, 1),
    ):
        if field not in result:
            continue
        value = result[field]
        if (not _number(value) or value < minimum or value > maximum
                or (field in {"target_minutes", "bpm_min", "bpm_max"} and value == 0)):
            raise ValueError(f"{field} must be finite and in the supported range")
    if type(result["max_tracks"]) is not int or not 1 <= result["max_tracks"] <= MAX_TRACKS:
        raise ValueError(f"max_tracks must be an integer in 1..{MAX_TRACKS}")
    if ("bpm_min" in result and "bpm_max" in result
            and result["bpm_min"] > result["bpm_max"]):
        raise ValueError("bpm_min cannot exceed bpm_max")
    result.setdefault("clean_only", False)
    if type(result["clean_only"]) is not bool:
        raise ValueError("clean_only must be boolean")
    if "use_feedback" in result and type(result["use_feedback"]) is not bool:
        raise ValueError("use_feedback must be boolean")
    for field in ("must_include", "exclude"):
        values = result.get(field, [])
        limit = MAX_TRACKS if field == "must_include" else MAX_INPUT_TRACKS
        if (not isinstance(values, list) or len(values) > limit
                or any(not _file_id(value) for value in values)
                or len(set(values)) != len(values)):
            raise ValueError(f"{field} must be a bounded list of unique exact file IDs")
        result[field] = sorted(values, key=_id_key)
    pins = result.get("pinned", [])
    if not isinstance(pins, list) or len(pins) > MAX_TRACKS:
        raise ValueError("pinned must be a list of at most 60 pins")
    normalized = []
    for pin in pins:
        if (not isinstance(pin, dict) or set(pin) != {"position", "file_id"}
                or type(pin["position"]) is not int
                or not 0 <= pin["position"] < result["max_tracks"]
                or not _file_id(pin["file_id"])):
            raise ValueError("each pin needs a valid 0-based position and exact file_id")
        normalized.append(dict(pin))
    result["pinned"] = sorted(normalized, key=lambda pin: (pin["position"], _id_key(pin["file_id"])))
    if "phases" in result:
        phases = result["phases"]
        if not isinstance(phases, list) or not 1 <= len(phases) <= MAX_PHASES:
            raise ValueError(f"phases must contain 1..{MAX_PHASES} ordered phase policies")
        normalized_phases = []
        for phase in phases:
            if (not isinstance(phase, dict) or set(phase) - {
                    "phase", "label", "target_minutes", "tolerance_minutes",
                    "bpm_min", "bpm_max", "clean_only", "energy_target", "must_include"}
                    or not isinstance(phase.get("phase"), str) or phase["phase"] not in PHASES):
                raise ValueError("each phase needs a supported phase and only phase-policy fields")
            label = phase.get("label", phase["phase"])
            if not isinstance(label, str) or not label.strip() or len(label) > 80:
                raise ValueError("phase label must be nonblank text of at most 80 characters")
            phase_policy = validate_policy({
                key: value for key, value in phase.items() if key not in {"phase", "label"}
            } | {"max_tracks": result["max_tracks"]})
            normalized_phases.append({
                key: value for key, value in phase_policy.items()
                if key not in {"max_tracks", "exclude", "pinned"}
            } | {"phase": phase["phase"], "label": label.strip()})
        if sum((Fraction(str(phase["target_minutes"])) for phase in normalized_phases),
               Fraction(0)) != Fraction(str(result["target_minutes"])):
            raise ValueError("phase targets must sum exactly to target_minutes")
        result["phases"] = normalized_phases
    return result


def _duration(track):
    value = track.get("duration_s")
    return Fraction(str(value)) if _number(value) and value > 0 else None


def _banned(track, policy):
    if track["id"] in policy.get("exclude", []):
        return "excluded"
    if _duration(track) is None:
        return "unknown_duration"
    if "bpm_min" in policy or "bpm_max" in policy:
        bpm = track.get("bpm")
        if not _number(bpm) or bpm <= 0:
            return "unknown_bpm"
        if bpm < policy.get("bpm_min", 0) or bpm > policy.get("bpm_max", math.inf):
            return "bpm_out_of_bounds"
    return _clean_ban(track) if policy["clean_only"] else None


def _clean_ban(track):
    versions = [extract_version_tags(track.get(field) or "")[1]
                for field in ("title", "version")]
    if any(version.is_dirty for version in versions):
        return "dirty"
    if not any(version.is_clean for version in versions):
        return "clean_unconfirmed"
    return None


def _records(tracks):
    if isinstance(tracks, (str, bytes, Mapping)):
        raise ValueError("tracks must be an iterable of exact file mappings")
    try:
        tracks = iter(tracks)
    except TypeError as exc:
        raise ValueError("tracks must be an iterable of exact file mappings") from exc
    records = []
    ids = set()
    for track in tracks:
        if len(records) >= MAX_INPUT_TRACKS:
            raise ValueError(f"tracks exceeds {MAX_INPUT_TRACKS} input records")
        if not isinstance(track, Mapping):
            raise ValueError("each track must be a mapping")
        record = dict(track)
        if not {"id", "title", "artist", "version", "path"} <= record.keys():
            raise ValueError("each track needs id, title, artist, version and path")
        if not _file_id(record["id"]) or record["id"] in ids:
            raise ValueError("track IDs must be valid and unique")
        if (any(not isinstance(record[field], str) or not record[field].strip()
                for field in ("title", "artist", "path"))
                or (record["version"] is not None and not isinstance(record["version"], str))
                or not song_identity(record["title"], record["artist"]).title):
            raise ValueError("tracks need nonblank identity/path and string-or-null version")
        try:
            json.dumps(record, allow_nan=False, sort_keys=True)
        except (TypeError, ValueError, OverflowError) as exc:
            raise ValueError("track records must be finite JSON data") from exc
        ids.add(record["id"])
        records.append(record)
    return sorted(records, key=lambda record: _id_key(record["id"]))


@dataclass(frozen=True)
class _State:
    path: tuple
    used: frozenset
    duration: Fraction
    score: float
    reasons: tuple
    phase_index: int = 0
    phase_duration: Fraction = Fraction(0)
    phase_ends: tuple = ()
    score_terms: tuple = ()


def _ordered_blocks(primary, groups, policy):
    """Intersect clusters with fixed phase memberships, then follow the local energy arc."""
    tracks = {row["id"]: row for row in primary["tracks"]}
    pins = {pin["position"]: pin["file_id"] for pin in policy["pinned"]}
    blocks = []
    start = 0
    for phase in primary.get("phases", [{"file_ids": list(tracks), "label": "Set"}]):
        members = set(phase["file_ids"])
        descending = phase["label"].lower().replace(" ", "_") == "last_dance"
        pending = []
        for group in groups:
            ids = sorted(members.intersection(group["track_ids"]), key=_id_key)
            if not ids:
                continue
            energies = [_energy(tracks[key]) for key in ids]
            known = [energy for energy in energies if energy is not None]
            level = sum(known) / len(known) if known else 0.5
            pending.append(((-level if descending else level, _id_key(ids[0])),
                            dict(group, track_ids=ids)))
        pending.sort(key=lambda pair: pair[0])
        while pending:
            for index, (_, group) in enumerate(pending):
                ids = group["track_ids"]
                end = start + len(ids)
                if all((start <= pos < end) == (key in ids) for pos, key in pins.items()):
                    blocks.append(group)
                    pending.pop(index)
                    start = end
                    break
            else:
                return []
    return blocks


# Fixed work per alternative keeps normal runs reproducible. Leave headroom for
# two passes (initial and grouped) and for rebuilding the public evidence.
_POLISH_STEPS = 384
_POLISH_SECONDS = 0.042


def _move(path, left, right, kind):
    """Permute an inclusive interval. Signed lengths relocate either end."""
    if kind == "swap":
        return path[:left] + (path[right],) + path[left + 1:right] + (path[left],) + path[right + 1:]
    segment = path[left:right + 1]
    if kind == "reverse":
        segment = segment[::-1]
    else:
        segment = segment[kind:] + segment[:kind]
    return path[:left] + segment + path[right + 1:]


def _proposal(rng, runs, step):
    start, stop = rng.choice(runs)
    left = rng.randrange(start, stop - 1)
    right = rng.randrange(left + 1, stop)
    kind = step % 4
    if kind == 0:
        return left, left + 1, "swap"
    if kind == 1:
        return left, right, "swap"
    if kind == 2:
        return left, right, "reverse"
    return left, right, rng.choice((-1, 1)) * rng.randint(1, min(3, right - left))


def _polish(states, pins, block_starts, edge, seed, playback_ok=None):
    """Search permutations only within unpinned runs of a phase and mini-set."""
    if not any(len(state.path) >= 20 for state in states):
        return states
    deadline = perf_counter() + _POLISH_SECONDS
    results = []
    for rank, state in enumerate(states):
        n = len(state.path)
        boundaries = sorted({0, n, *state.phase_ends, *block_starts, *pins,
                             *(pos + 1 for pos in pins)})
        runs = [(a, b) for a, b in zip(boundaries, boundaries[1:]) if b - a >= 2]
        if n < 20 or not runs:
            results.append(state)
            continue
        rng = Random(seed + rank)
        stages = [bisect_right(state.phase_ends, i) for i in range(n)]

        def evaluate(path):
            # Directed edges, including the successor of a moved segment. Add
            # left-to-right exactly like the beam (even for floating point ties).
            items = []
            points = 0.0
            previous = None
            for pos, index in enumerate(path):
                item = edge(stages[pos], None if pos in block_starts else previous, index)
                items.append(item)
                points += item[0]
                previous = index
            return points, items

        def with_handoffs(path, items):
            return sum(edge(stages[i], path[i - 1], index)[0]
                       if i and i in block_starts else items[i][0]
                       for i, index in enumerate(path))

        # Keep each grouped result in its original rank. Its published score
        # includes handoffs and can rank differently from the independent beam.
        reserved = {other.path for other in results + states[rank + 1:]} if block_starts else set()
        current = best = state
        floor = with_handoffs(state.path, evaluate(state.path)[1]) if block_starts else None
        # The beam often leaves a difficult final track. Try inserting each
        # run's tail at every earlier slot during the greedy half.
        insertions = [(i, stop - 1) for start, stop in runs for i in range(start, stop - 1)]
        for step in range(_POLISH_STEPS):
            if perf_counter() >= deadline:
                # Never publish a timing-dependent prefix of the search.
                return states
            if step == _POLISH_STEPS // 2:
                current = best
            if step >= _POLISH_STEPS // 2 and insertions:
                left, right = insertions.pop()
                move = -1
            else:
                left, right, move = _proposal(rng, runs, step)
            path = _move(current.path, left, right, move)
            if playback_ok and not playback_ok(current.path, path, left, right):
                continue
            points, items = evaluate(path)
            gain = points - current.score
            # Cool from two score points, then descend greedily from the incumbent.
            temperature = 2 - 4 * step / _POLISH_STEPS
            if gain < 0 and (temperature <= 0 or rng.random() >= math.exp(gain / temperature)):
                continue
            current = replace(state, path=path, score=points,
                              reasons=tuple(item[1] for item in items),
                              score_terms=tuple(item[2] for item in items))
            if (points >= best.score and path not in reserved
                    and (floor is None or with_handoffs(path, items) >= floor)):
                best = current
        results.append(best)
    if block_starts:
        return results
    # A shared optimum should not displace other distinct beam orders.
    unique = {}
    for candidate in results + states:
        if candidate.path not in unique or candidate.score > unique[candidate.path].score:
            unique[candidate.path] = candidate
    return list(unique.values())


def plan_set(tracks, policy, *, playback=None, curated_playlist_support=None,
             curated_playlist_next=None, play_if_possible_ids=(), ai_mini_sets=False,
             vibe_notes="", caller=None, cache_dir=None, spend_cap=None, polish_seed=0):
    """Freeze the primary selection and phase membership before optional clustering.

    For orders of 20 or more tracks, polish_seed selects a reproducible local
    search stream per alternative without changing the serialized policy.
    A second bounded beam harmonizes each block independently, retaining the normal
    feasibility checks, including reviewed overlaps. Any failure keeps the original plan.
    """
    if type(polish_seed) is not int:
        raise ValueError("polish_seed must be an integer")
    if type(ai_mini_sets) is not bool:
        raise ValueError("ai_mini_sets must be boolean")
    if not isinstance(vibe_notes, str) or len(vibe_notes) > 500:
        raise ValueError("vibe_notes must be text of at most 500 characters")
    options = dict(polish_seed=polish_seed, playback=playback,
                   curated_playlist_support=curated_playlist_support,
                   curated_playlist_next=curated_playlist_next,
                   play_if_possible_ids=tuple(play_if_possible_ids) if ai_mini_sets else play_if_possible_ids)
    baseline = _plan_set(tracks, policy, **options)
    if not ai_mini_sets:
        return baseline

    from .mini_sets import cluster, fallback
    if not baseline["feasible"]:
        return baseline | {"mini_sets": fallback("constraints", "No feasible selection to group.")}
    primary = baseline["alternatives"][0]
    chosen = primary["tracks"]
    rules = validate_policy(policy)
    try:
        meta = cluster(chosen, rules, vibe_notes, caller=caller, cache_dir=cache_dir, spend_cap=spend_cap)
        if meta["used_fallback"]:
            return baseline | {"mini_sets": meta}
        blocks = _ordered_blocks(primary, meta["groups"], rules)
        if blocks:
            rules.update(max_tracks=len(chosen), must_include=[row["id"] for row in chosen])
            ends = [phase["end_position"] for phase in primary.get("phases", [])]
            preferred = set(options["play_if_possible_ids"])
            options["play_if_possible_ids"] = preferred.intersection(rules["must_include"])
            grouped = _plan_set(chosen, rules, blocks=blocks, fixed_ends=ends, **options)
            if grouped["feasible"]:
                first = grouped["alternatives"][0]
                offset = 0
                for block in blocks:
                    end = offset + len(block["track_ids"])
                    block["track_ids"] = [track["id"] for track in first["tracks"][offset:end]]
                    handoff = None
                    if end < len(chosen):
                        pivot = first["transitions"][end - 1]
                        handoff = "echo_out" if pivot["tier"] == "clash" else pivot["camelot_move"]
                    block["handoff_to_next"] = handoff
                    offset = end
                return baseline | {"alternatives": grouped["alternatives"],
                                   "mini_sets": meta | {"groups": blocks}}
        meta = fallback("constraints", "Grouping conflicted with the plan constraints.",
                        meta["model"], meta["cache_hit"])
    except Exception:
        meta = fallback("unavailable", "Mini-set planning could not finish.")
    return baseline | {"mini_sets": meta}


def _plan_set(tracks, policy, *, playback, curated_playlist_support, curated_playlist_next,
              play_if_possible_ids, polish_seed, blocks=None, fixed_ends=()):
    """Return feasible exact-file alternatives, or explicit conflict/search evidence.

    No event interpretation, filesystem access, global RNG, or writes.
    The caller must prefilter event scope and song-level/event prohibitions.
    Optional playback timing is accepted only from explicit reviewed windows.
    """
    policy = validate_policy(policy)
    records = _records(tracks)
    playback_enabled = playback is not None
    playback_windows, playback_overlaps, playback_spans = {}, {}, {}
    if playback_enabled:
        from .transitions import transition_report, validate_playback
        playback = validate_playback(playback)
        if any(not isinstance(record["id"], str) for record in records):
            raise ValueError("reviewed playback planning requires string file IDs")
        playback_windows = {item["file_id"]: item for item in playback["windows"]}
        playback_overlaps = {
            (item["from_id"], item["to_id"]): Fraction(str(item["seconds"]))
            for item in playback["overlaps"]
        }

        def playback_filter(record):
            window = playback_windows.get(record["id"])
            if window is None:
                return "missing_play_window"
            if window["content_hash"] != record.get("content_hash"):
                return "window_hash_mismatch"
            if not window["reviewed"]:
                return "window_not_reviewed"
            duration = _duration(record)
            if duration is None or Fraction(str(window["exit_s"])) > duration:
                return "window_outside_file"
            playback_spans[record["id"]] = (
                Fraction(str(window["exit_s"])) - Fraction(str(window["entry_s"])))
            return None

    def planning_duration(record):
        return (playback_spans[record["id"]] if playback_enabled else _duration(record))

    target = Fraction(str(policy["target_minutes"])) * 60
    tolerance = Fraction(str(policy["tolerance_minutes"])) * 60
    lower, upper = max(Fraction(0), target - tolerance), target + tolerance
    diagnostics = {
        "status": None, "search_complete": True, "truncated_by": [],
        "input_count": len(records), "eligible_count": 0, "candidate_count": 0,
        "filtered": {}, "expansions": 0,
        "limits": {"input_tracks": MAX_INPUT_TRACKS, "candidates": MAX_CANDIDATES,
                   "beam_width": BEAM_WIDTH, "expansions": MAX_EXPANSIONS,
                   "alternatives": MAX_ALTERNATIVES, "max_tracks": MAX_TRACKS},
    }
    unresolved = []

    def finish(alternatives):
        diagnostics["search_complete"] = not diagnostics["truncated_by"]
        diagnostics["status"] = (
            "feasible" if alternatives else
            "search_exhausted" if diagnostics["truncated_by"] else "infeasible"
        )
        return {"planner_version": PLANNER_VERSION, "feasible": bool(alternatives),
                "alternatives": alternatives, "diagnostics": diagnostics,
                "unresolved": unresolved}

    def conflict(code, **details):
        unresolved.append({"code": code, **details})

    by_id = {record["id"]: record for record in records}
    filtered = {}
    for record in records:
        reason = _banned(record, policy)
        if reason is None and playback_enabled:
            reason = playback_filter(record)
        filtered[record["id"]] = reason
    diagnostics["filtered"] = dict(sorted(Counter(
        reason for reason in filtered.values() if reason
    ).items()))
    eligible = [record for record in records if filtered[record["id"]] is None]
    diagnostics["eligible_count"] = len(eligible)
    phases = policy.get("phases", [policy | {"phase": "generic", "label": "Set"}])
    phase_bounds = [
        (max(Fraction(0), Fraction(str(phase["target_minutes"])) * 60 -
             Fraction(str(phase["tolerance_minutes"])) * 60),
         (Fraction(str(phase["target_minutes"])) +
          Fraction(str(phase["tolerance_minutes"]))) * 60)
        for phase in phases
    ]
    required = (set(policy["must_include"]) | {pin["file_id"] for pin in policy["pinned"]}
                | {file_id for phase in phases for file_id in phase["must_include"]})
    phase_required = {}
    if "phases" in policy:
        for phase_index, phase in enumerate(phases):
            for file_id in phase["must_include"]:
                if file_id in phase_required:
                    conflict("file_required_in_multiple_phases", file_id=file_id)
                phase_required[file_id] = phase_index
                if file_id in by_id and _banned(by_id[file_id], phase):
                    conflict("phase_required_file_ineligible", phase_index=phase_index,
                             file_id=file_id, reason=_banned(by_id[file_id], phase))
    pins = {}
    pin_positions = {}
    for pin in policy["pinned"]:
        position, file_id = pin["position"], pin["file_id"]
        if position in pins and pins[position] != file_id:
            conflict("pin_position_conflict", position=position)
        if file_id in pin_positions and pin_positions[file_id] != position:
            conflict("file_pinned_twice", file_id=file_id)
        pins[position] = file_id
        pin_positions[file_id] = position
    required_identities = {}
    for file_id in sorted(required, key=_id_key):
        if file_id not in by_id:
            conflict("required_file_missing", file_id=file_id)
            continue
        if filtered[file_id]:
            conflict("required_file_ineligible", file_id=file_id, reason=filtered[file_id])
        record = by_id[file_id]
        identity = song_identity(record["title"], record["artist"])
        if identity in required_identities and required_identities[identity] != file_id:
            conflict("required_song_repeated", file_ids=sorted(
                [required_identities[identity], file_id], key=_id_key))
        required_identities[identity] = file_id
    if len(required) > policy["max_tracks"]:
        conflict("required_capacity", required_count=len(required))
    if len(phases) > policy["max_tracks"]:
        conflict("phase_capacity", phase_count=len(phases))
    if unresolved:
        return finish([])

    # Other edits of a required song cannot ever satisfy its exact-file obligation.
    eligible = [record for record in eligible
                if required_identities.get(song_identity(record["title"], record["artist"]),
                                           record["id"]) == record["id"]]
    min_count = max(len(phases), max(pins, default=-1) + 1, len(required))
    groups = defaultdict(list)
    for record in eligible:
        groups[song_identity(record["title"], record["artist"])].append(record)
    maxima = sorted((max(planning_duration(record) for record in group)
                     for group in groups.values()), reverse=True)
    if (len(groups) < min_count or sum(maxima[:policy["max_tracks"]], Fraction(0)) < lower
            or (not playback_enabled
                and sum((_duration(by_id[file_id]) for file_id in required), Fraction(0)) > upper)):
        conflict("duration_or_capacity_impossible")
        return finish([])

    curated_playlist_support = curated_playlist_support or {}
    curated_playlist_next = curated_playlist_next or {}
    preferred_ids = frozenset(play_if_possible_ids)
    if any(not isinstance(file_id, str) or file_id not in {record["id"] for record in records}
           for file_id in preferred_ids):
        raise ValueError("play_if_possible_ids must refer to exact candidate file IDs.")
    contexts = [SetlistContext(
                    explicit_phase=phase["phase"],
                    energy_target=phase.get("energy_target", policy.get("energy_target")),
                    curated_playlist_support=curated_playlist_support,
                    curated_playlist_next=curated_playlist_next,
                )
                for phase in phases]
    scoring_phases = [select_phase(context) for context in contexts]
    settings = SetlistSettings.from_policy(policy)

    def score(record, previous, phase_index=0):
        points, reasons, terms = score_candidate_with_terms(
            song_identity(record["title"], record["artist"]), record, contexts[phase_index],
            scoring_phases[phase_index], settings,
            now_playing=previous, tempo_stage=phases[phase_index]["label"],
            playing_identity=(song_identity(previous["title"], previous["artist"])
                              if previous is not None else None),
            must_play=False, play_if_possible=record["id"] in preferred_ids, relevant_song_cue=False,
            guest_requested=False, floor_filler=False,
        )
        rating = record.get("dj_rating", 0)
        if policy.get("use_feedback") and type(rating) is int and rating in (-1, 1):
            preference_points = rating * 5
            terms += ({
                "factor": "explicit_dj_preference",
                "label": "Explicit DJ preference",
                "points": float(preference_points),
                "weight": 5.0,
                "fit": float(rating),
                "evidence": {"rating": rating},
            },)
            return (points + preference_points,
                    tuple(reasons) + ("Explicit DJ preference: " + str(rating),), terms)
        return points, reasons, terms

    preferences = {}
    for group in groups.values():
        representative = min(group, key=lambda record: _id_key(record["id"]))
        ranked = rank_candidates(group, representative["artist"], representative["title"],
                                 MatchConfig())
        preferences.update((record["id"], index) for index, (record, _) in enumerate(ranked))
    eligible.sort(key=lambda record: (-max(score(record, None, index)[0] for index in range(len(phases))),
                                     preferences[record["id"]],
                                     _id_key(record["id"])))
    if len(eligible) > MAX_CANDIDATES:
        diagnostics["truncated_by"].append("candidate_limit")
        selected = [record for record in eligible if record["id"] in required]
        other = [record for record in eligible if record["id"] not in required]
        slots = MAX_CANDIDATES - len(selected)
        selected.extend(other[:slots // 2])
        remaining = sorted(other[slots // 2:],
                           key=lambda record: (planning_duration(record), _id_key(record["id"])))
        slots = MAX_CANDIDATES - len(selected)
        selected.extend(remaining[index * len(remaining) // slots] for index in range(slots))
        eligible = selected
    candidates = sorted(eligible, key=lambda record: _id_key(record["id"]))
    diagnostics["candidate_count"] = len(candidates)
    identities = [song_identity(record["title"], record["artist"]) for record in candidates]
    durations = [planning_duration(record) for record in candidates]
    if playback_enabled:
        possible_pairs = [
            (left, right) for left in range(len(candidates))
            for right in range(len(candidates)) if identities[left] != identities[right]
        ]
        missing_pairs = sum(
            (candidates[left]["id"], candidates[right]["id"]) not in playback_overlaps
            for left, right in possible_pairs
        )
        invalid_pairs = sum(
            (candidates[left]["id"], candidates[right]["id"]) in playback_overlaps
            and playback_overlaps[(candidates[left]["id"], candidates[right]["id"])]
            > min(durations[left], durations[right])
            for left, right in possible_pairs
        )
        index_by_file_id = {record["id"]: index for index, record in enumerate(candidates)}
        incoming, outgoing = defaultdict(list), defaultdict(list)
        for (from_id, to_id), seconds in playback_overlaps.items():
            if from_id in index_by_file_id and to_id in index_by_file_id:
                from_index, to_index = index_by_file_id[from_id], index_by_file_id[to_id]
                outgoing[from_index].append((to_index, seconds))
                incoming[to_index].append((from_index, seconds))
        combined_overlap_conflicts = sum(
            incoming_seconds + outgoing_seconds > durations[middle]
            for middle in range(len(candidates))
            for left, incoming_seconds in incoming[middle]
            for right, outgoing_seconds in outgoing[middle]
            if identities[left] != identities[right]
        )
        diagnostics["playback_evidence"] = {
            "candidate_directed_pairs": len(possible_pairs),
            "missing_overlap_pairs": missing_pairs,
            "overlaps_exceed_play_windows": invalid_pairs,
            "combined_overlap_conflicts": combined_overlap_conflicts,
        }
    index_by_id = {record["id"]: index for index, record in enumerate(candidates)}
    block_choices = []
    block_starts = set()
    for block in blocks or ():
        block_starts.add(len(block_choices))
        indices = tuple(index_by_id[key] for key in block["track_ids"])
        block_choices.extend([indices] * len(indices))
    required_indices = frozenset(index_by_id[file_id] for file_id in required)
    pin_indices = {position: index_by_id[file_id] for position, file_id in pins.items()}
    reserved = {index_by_id[file_id]: position for file_id, position in pin_positions.items()}
    max_duration = max(durations, default=Fraction(0))
    # Reserve enough breadth budget to reach the final requested position.
    horizon_choices = sum(1 if position in pin_indices else len(candidates)
                          for position in range(policy["max_tracks"]))
    if len(phases) > 1:
        horizon_choices *= 2
    beam_width = min(BEAM_WIDTH, max(1, MAX_EXPANSIONS // max(1, horizon_choices)))
    diagnostics["limits"]["beam_width"] = beam_width
    score_cache = {}

    def edge(phase_index, previous, index):
        key = (phase_index, previous, index)
        if key not in score_cache:
            score_cache[key] = score(
                candidates[index], candidates[previous] if previous is not None else None,
                phase_index)
        return score_cache[key]

    found = {}
    beam = [_State((), frozenset(), Fraction(0), 0.0, ())]
    budget_exhausted = False

    def order(state):
        return (abs(state.duration - target), -state.score, state.path, state.phase_ends)

    def phase_options(state):
        yield state.phase_index, state.phase_duration, state.phase_ends
        phase_lower, phase_upper = phase_bounds[state.phase_index]
        start = state.phase_ends[-1] if state.phase_ends else 0
        pending = set(phases[state.phase_index]["must_include"]) - {
            candidates[index]["id"] for index in state.path[start:]
        }
        if (state.phase_index + 1 < len(phases) and len(state.path) > start and not pending
                and (playback_enabled
                     or phase_lower <= state.phase_duration <= phase_upper)):
            yield state.phase_index + 1, Fraction(0), state.phase_ends + (len(state.path),)

    for position in range(policy["max_tracks"]):
        next_states = []
        expanded = [(state, phase_index, phase_duration, phase_ends)
                    for state in beam
                    for phase_index, phase_duration, phase_ends in phase_options(state)]
        for state, phase_index, phase_duration, phase_ends in expanded:
            if blocks and phase_index != bisect_right(fixed_ends, position):
                continue
            choices = ([pin_indices[position]] if position in pin_indices
                       else block_choices[position] if blocks else range(len(candidates)))
            for index in choices:
                if diagnostics["expansions"] >= MAX_EXPANSIONS:
                    budget_exhausted = True
                    break
                diagnostics["expansions"] += 1
                if (identities[index] in state.used
                        or reserved.get(index, position) != position
                        or (candidates[index]["id"] in phase_required
                            and phase_required[candidates[index]["id"]] != phase_index)
                        or ("phases" in policy and _banned(candidates[index], phases[phase_index]))):
                    continue
                previous = state.path[-1] if state.path else None
                overlap = Fraction(0)
                if playback_enabled and previous is not None:
                    pair = (candidates[previous]["id"], candidates[index]["id"])
                    overlap = playback_overlaps.get(pair)
                    if overlap is None or overlap > min(durations[previous], durations[index]):
                        continue
                    if len(state.path) > 1:
                        earlier_id = candidates[state.path[-2]]["id"]
                        previous_id = candidates[previous]["id"]
                        incoming = playback_overlaps[(earlier_id, previous_id)]
                        if incoming + overlap > durations[previous]:
                            continue
                increment = durations[index] - overlap
                duration = state.duration + increment
                phase_changed = phase_index != state.phase_index
                if playback_enabled and phase_changed:
                    completed_phase_duration = state.phase_duration - overlap
                    if not phase_bounds[state.phase_index][0] <= completed_phase_duration \
                            <= phase_bounds[state.phase_index][1]:
                        continue
                    local_duration = durations[index]
                else:
                    local_duration = phase_duration + increment
                path = state.path + (index,)
                pending = required_indices.difference(path)
                slots_left = policy["max_tracks"] - len(path)
                if (duration > upper
                        or (not playback_enabled and local_duration > phase_bounds[phase_index][1])
                        or slots_left < len(phases) - phase_index - 1
                        or len(pending) > slots_left
                        or duration + max_duration * slots_left < lower
                        or (not playback_enabled
                            and duration + sum((durations[i] for i in pending), Fraction(0)) > upper)):
                    continue
                # Keep the incoming pivot out of the independent block optimization.
                if position in block_starts:
                    previous = None
                points, reasons, score_terms = edge(phase_index, previous, index)
                child = _State(path, state.used | {identities[index]}, duration,
                               state.score + points, state.reasons + (reasons,),
                               phase_index, local_duration, phase_ends,
                               state.score_terms + (score_terms,))
                if (len(path) >= min_count and not pending and lower <= duration <= upper
                        and phase_index == len(phases) - 1
                        and phase_bounds[phase_index][0] <= local_duration
                        <= phase_bounds[phase_index][1]):
                    found[(path, phase_ends)] = child
                    if len(found) > MAX_ALTERNATIVES:
                        del found[max(found, key=lambda key: order(found[key]))]
                if slots_left and duration < upper:
                    next_states.append(child)
            if budget_exhausted:
                break
        if budget_exhausted:
            diagnostics["truncated_by"].append("expansion_limit")
            break
        next_states.sort(key=lambda state: (
            len(required_indices.difference(state.path)),
            max(Fraction(0), lower - state.duration),
            -state.score, state.path, state.phase_ends,
        ))
        if len(next_states) > beam_width and "beam_width" not in diagnostics["truncated_by"]:
            diagnostics["truncated_by"].append("beam_width")
        beam = next_states[:beam_width]
        if not beam:
            break

    def overlap_at(path, i):
        pair = (candidates[path[i]]["id"], candidates[path[i + 1]]["id"])
        return playback_overlaps.get(pair)

    def playback_ok(old, new, left, right):
        # Preserve each slot's exact outgoing overlap, hence every phase total.
        # A moved file must still accommodate both of its incident overlaps.
        incoming = Fraction(0)
        for i in range(max(0, left - 1), right + 1):
            outgoing = Fraction(0)
            if i + 1 < len(new):
                outgoing = overlap_at(new, i)
                if outgoing != overlap_at(old, i):
                    return False
            if incoming + outgoing > durations[new[i]]:
                return False
            incoming = outgoing
        return True

    states = _polish(sorted(found.values(), key=order), pins, block_starts, edge,
                     polish_seed, playback_ok if playback_enabled else None)
    alternatives = []
    if not blocks:
        # Stable ties prefer the independently seeded searches over their backups.
        states.sort(key=lambda state: (abs(state.duration - target), -state.score))
    for state in states[:MAX_ALTERNATIVES]:
        chosen = [candidates[index] for index in state.path]
        full_file_duration = sum((_duration(record) for record in chosen), Fraction(0))
        planned_duration = sum((planning_duration(record) for record in chosen), Fraction(0))
        if playback_enabled:
            for left, right in zip(chosen, chosen[1:]):
                planned_duration -= playback_overlaps[(left["id"], right["id"])]
        # Recheck the public contract independently of search heuristics.
        chosen_ids = {record["id"] for record in chosen}
        chosen_identities = {song_identity(record["title"], record["artist"])
                             for record in chosen}
        if (not 1 <= len(chosen) <= policy["max_tracks"]
                or len(chosen_ids) != len(chosen) or len(chosen_identities) != len(chosen)
                or not required <= chosen_ids
                or any(position >= len(chosen) or chosen[position]["id"] != file_id
                       for position, file_id in pins.items())
                or any(_banned(record, policy) for record in chosen)
                or planned_duration != state.duration
                or not lower <= planned_duration <= upper):
            raise AssertionError("planner produced an invalid alternative")
        if blocks:
            # Report actual adjacent-track evidence, including pivots.
            scored = [score(row, chosen[pos - 1] if pos else None,
                            bisect_right(state.phase_ends, pos)) for pos, row in enumerate(chosen)]
            state = replace(state, score=sum(item[0] for item in scored),
                            reasons=tuple(item[1] for item in scored),
                            score_terms=tuple(item[2] for item in scored))
        alternative = {
            "tracks": chosen, "duration_s": float(state.duration),
            "delta_s": float(state.duration - target), "score": state.score,
            "reasons": [
                ("All hard constraints satisfied; duration uses explicit reviewed play windows "
                 "and overlaps." if playback_enabled else
                 "All hard constraints satisfied; duration uses full file lengths."),
                "Ordered by duration fit, then shared transition, energy, explicit DJ-feedback "
                "and imported DJ-curated CSV playlist evidence score."],
            "transitions": [
                {"from_id": left["id"], "to_id": right["id"],
                 **transition_match(left, right, settings,
                                    energy_stage=phases[bisect_right(state.phase_ends, pos)]["label"])}
                for pos, (left, right) in enumerate(zip(chosen, chosen[1:]), start=1)
            ],
            "track_reasons": [
                {"file_id": record["id"], "reasons": list(reasons)}
                for record, reasons in zip(chosen, state.reasons)
            ],
            "track_score_terms": [
                {"file_id": record["id"], "terms": list(terms)}
                for record, terms in zip(chosen, state.score_terms)
            ],
        }
        if playback_enabled:
            timing = transition_report(chosen, playback)
            if (timing["status"] != "estimated"
                    or Fraction(str(timing["estimated_elapsed_s"])) != state.duration):
                raise AssertionError("planner produced incomplete reviewed-playback timing evidence")
            alternative.update({
                "duration_basis": "reviewed_playback_estimate",
                "full_file_duration_s": float(full_file_duration),
                "play_window_subtotal_s": timing["play_window_subtotal_s"],
                "estimated_elapsed_s": timing["estimated_elapsed_s"],
                "transition_evidence": timing,
            })
        alternatives.append(alternative)
        if "phases" in policy:
            schedule = []
            start = 0
            elapsed = Fraction(0)
            for phase_index, end in enumerate(state.phase_ends + (len(chosen),)):
                phase_tracks = chosen[start:end]
                phase_policy = phases[phase_index]
                duration = sum((planning_duration(record) for record in phase_tracks), Fraction(0))
                if playback_enabled:
                    for position in range(start, end - 1):
                        duration -= playback_overlaps[
                            (chosen[position]["id"], chosen[position + 1]["id"])]
                    if end < len(chosen):
                        duration -= playback_overlaps[
                            (chosen[end - 1]["id"], chosen[end]["id"])]
                if (not phase_tracks or not phase_bounds[phase_index][0] <= duration <= phase_bounds[phase_index][1]
                        or any(_banned(record, phase_policy) for record in phase_tracks)
                        or not set(phase_policy["must_include"]) <= {record["id"] for record in phase_tracks}):
                    raise AssertionError("planner produced an invalid phase")
                schedule.append({
                    "phase_index": phase_index, "phase": phase_policy["phase"],
                    "label": phase_policy["label"], "start_position": start, "end_position": end,
                    "start_s": float(elapsed), "end_s": float(elapsed + duration),
                    "duration_s": float(duration),
                    "delta_s": float(duration - Fraction(str(phase_policy["target_minutes"])) * 60),
                    "energy_target": scoring_phases[phase_index].energy_target,
                    "file_ids": [record["id"] for record in phase_tracks],
                })
                start = end
                elapsed += duration
            alternatives[-1]["phases"] = schedule
    if not alternatives:
        conflict("search_exhausted" if diagnostics["truncated_by"] else "no_feasible_set")
    return finish(alternatives)

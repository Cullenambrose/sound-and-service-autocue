"""Transparent rule-based score terms for local next-song recommendations."""
from dataclasses import dataclass
import math
import re
import sys
from typing import Any, Mapping, Optional, Tuple

from .phase import PhaseState
from .types import SetlistContext, SongIdentity

GENRES = (
    "Pop", "Hip Hop", "R&B", "Rock", "Dance / EDM", "House", "Latin", "Country",
    "Throwback", "Slow / Ballad",
)

_MAJOR_CAMELOT = {
    "ab": "1B", "g#": "1B", "eb": "2B", "d#": "2B", "bb": "3B", "a#": "3B",
    "f": "4B", "c": "5B", "g": "6B", "d": "7B", "a": "8B", "e": "9B",
    "b": "10B", "cb": "10B", "f#": "11B", "gb": "11B", "db": "12B", "c#": "12B",
}
_MINOR_CAMELOT = {
    "fm": "1A", "cm": "2A", "gm": "3A", "dm": "4A", "am": "5A", "em": "6A",
    "bm": "7A", "f#m": "8A", "gbm": "8A", "c#m": "9A", "dbm": "9A",
    "g#m": "10A", "abm": "10A", "d#m": "11A", "ebm": "11A", "a#m": "12A", "bbm": "12A",
}


HARMONIZE_FIELDS = {"bpm_key_balance", "harmonic_mode", "tempo_direction", "max_bpm_jump"}


@dataclass(frozen=True)
class SetlistSettings:
    """Weights are additive score points; hard exclusions are not configurable.

    bpm_window is a relative fraction around the playing tempo (0.08 = 8%).
    Half/double-time is off by default. Transition weights are normalized as
    outgoing probabilities. Energy values accept either 0..1 or 0..100.
    """
    must_play_weight: float = 100.0
    play_if_possible_weight: float = 30.0
    song_cue_weight: float = 25.0
    guest_request_weight: float = 35.0
    floor_filler_weight: float = 18.0
    markov_weight: float = 20.0
    curated_playlist_weight: float = 45.0
    curated_playlist_sequence_weight: float = 30.0
    bpm_weight: float = 12.0
    camelot_weight: float = 8.0
    energy_slope_weight: float = 10.0
    genre_continuity_weight: float = 6.0
    bpm_window: float = 0.08
    half_double_time: bool = False

    bpm_key_balance: float = 0.5
    harmonic_mode: str = "safe"
    tempo_direction: str = "any"
    max_bpm_jump: Optional[float] = None

    @classmethod
    def from_policy(cls, policy):
        if "max_bpm_jump" in policy and policy["max_bpm_jump"] is None:
            raise ValueError("max_bpm_jump must be positive when supplied")
        return cls(**{key: policy[key] for key in HARMONIZE_FIELDS if key in policy})

    def __post_init__(self):
        balance = self.bpm_key_balance
        if type(balance) not in (int, float) or not 0 <= balance <= 1:
            raise ValueError("bpm_key_balance must be a number in 0..1")
        cap = self.max_bpm_jump
        if cap is not None and (type(cap) not in (int, float) or not 0 < cap <= sys.float_info.max):
            raise ValueError("max_bpm_jump must be positive and finite")
        if self.harmonic_mode not in ("safe", "bold"):
            raise ValueError("harmonic_mode must be safe or bold")
        if self.tempo_direction not in ("any", "ascending", "descending", "phase_arc"):
            raise ValueError("invalid tempo_direction")
        if not math.isfinite(self.bpm_window) or self.bpm_window <= 0:
            raise ValueError("bpm_window must be a positive fraction.")
        for name in (
            "must_play_weight", "play_if_possible_weight", "song_cue_weight",
            "guest_request_weight", "floor_filler_weight", "markov_weight",
            "curated_playlist_weight", "curated_playlist_sequence_weight",
            "bpm_weight", "camelot_weight", "energy_slope_weight",
            "genre_continuity_weight",
        ):
            if not math.isfinite(getattr(self, name)):
                raise ValueError(f"{name} must be finite.")


def _number(value) -> Optional[float]:
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    return number if math.isfinite(number) else None


def _bpm(track: Mapping[str, Any]) -> Optional[float]:
    value = _number(track.get("bpm", track.get("tempo")))
    return value if value and value > 0 else None


def _energy(track: Mapping[str, Any]) -> Optional[float]:
    value = _number(track.get("energy"))
    if value is None:
        return None
    if 1 < value <= 100:
        value /= 100
    return min(1.0, max(0.0, value))


def _genre(track: Mapping[str, Any]) -> Optional[str]:
    raw = track.get("genre")
    if not isinstance(raw, str):
        return None
    return next((genre for genre in GENRES if genre.casefold() == raw.strip().casefold()), None)


def camelot_key(track: Mapping[str, Any]) -> Optional[str]:
    """Read an explicit Camelot key or convert common musical-key tag spellings."""
    for field in ("camelot", "camelot_key", "key"):
        raw = track.get(field)
        if not isinstance(raw, str):
            continue
        text = raw.strip().casefold()
        match = re.search(r"\b(1[0-2]|[1-9])\s*([ab])\b", text)
        if match:
            return f"{int(match.group(1))}{match.group(2).upper()}"
        normalized = re.sub(r"[\s_-]+", "", text).replace("major", "").replace("minor", "m")
        normalized = normalized.replace("♭", "b").replace("♯", "#")
        if normalized in _MAJOR_CAMELOT:
            return _MAJOR_CAMELOT[normalized]
        if normalized in _MINOR_CAMELOT:
            return _MINOR_CAMELOT[normalized]
    return None


def _bpm_fit(candidate: Mapping[str, Any], playing: Mapping[str, Any], settings: SetlistSettings):
    candidate_bpm, playing_bpm = _bpm(candidate), _bpm(playing)
    if candidate_bpm is None or playing_bpm is None:
        return None
    targets = [playing_bpm]
    if settings.half_double_time:
        targets.extend((playing_bpm / 2, playing_bpm * 2))
    best = None
    for target in targets:
        deviation = abs(candidate_bpm - target) / target
        if deviation <= settings.bpm_window:
            fit = 1.0 - deviation / settings.bpm_window
            best = fit if best is None else max(best, fit)
    return best if best is not None else 0.0


_KEY_FITS = {"same": 1.0, "relative": 0.8, "+1": 0.7, "-1": 0.7,
             "+2 energy boost": 0.6, "diagonal": 0.5, "clash": 0.0, "unknown": None}


def _camelot_move(outgoing, incoming, mode):
    """Only forward +2 earns the bold boost, including across 12 -> 1."""
    if not outgoing or not incoming:
        return "unknown"
    step = (int(incoming[:-1]) - int(outgoing[:-1])) % 12
    same_letter = outgoing[-1] == incoming[-1]
    if step == 0:
        return "same" if same_letter else "relative"
    if step in (1, 11):
        if same_letter:
            return "+1" if step == 1 else "-1"
        if mode == "bold":
            return "diagonal"
    if mode == "bold" and same_letter and step == 2:
        return "+2 energy boost"
    return "clash"


def _camelot_fit(candidate, playing, harmonic_mode="safe"):
    return _KEY_FITS[_camelot_move(camelot_key(playing), camelot_key(candidate), harmonic_mode)]


def _bpm_delta(outgoing, incoming):
    """Measure in incoming BPM, comparing the same outgoing tempos as _bpm_fit."""
    start, end = _bpm(outgoing), _bpm(incoming)
    if start is None or end is None:
        return None
    return min(end - start, end - start / 2, end - start * 2, key=abs)


def _tempo_fit(delta, direction, stage):
    if direction == "phase_arc":
        stage = (stage or "").strip().casefold().replace("-", "_").replace(" ", "_")
        direction = {"warm_up": "ascending", "build": "ascending", "peak": "steady",
                     "last_dance": "descending"}.get(stage, "any")
    if direction == "any" or delta is None:
        return None
    if direction == "steady":
        return 1 if delta == 0 else -1
    if delta == 0:
        return 0
    return 1 if (delta > 0) == (direction == "ascending") else -1


def _over_cap(delta, settings):
    return (delta is not None and settings.max_bpm_jump is not None
            and abs(delta) > settings.max_bpm_jump)


def transition_match(track_a, track_b, policy_or_settings=None, *, energy_stage=None):
    """Explain one directed transition. Small changes are at most three BPM."""
    settings = policy_or_settings
    if not isinstance(settings, SetlistSettings):
        policy = {} if settings is None else settings
        if not isinstance(policy, Mapping):
            raise ValueError("expected a policy or SetlistSettings")
        settings = SetlistSettings.from_policy(policy)
        energy_stage = energy_stage or policy.get("energy_stage") or policy.get("phase")
    left, right = camelot_key(track_a), camelot_key(track_b)
    move = _camelot_move(left, right, settings.harmonic_mode)
    delta = _bpm_delta(track_a, track_b)
    parts = [f"{left or '?'} -> {right or '?'} ({move})",
             "Unknown BPM" if delta is None else f"{delta:+g} BPM"]
    over_cap = _over_cap(delta, settings)
    against_direction = _tempo_fit(delta, settings.tempo_direction, energy_stage) == -1
    if over_cap:
        parts.append("Over BPM cap")
    if against_direction:
        parts.append("Against tempo direction")
    if move == "clash" or over_cap or against_direction:
        tier = "clash"
    elif move in ("diagonal", "+2 energy boost"):
        tier = "blue"
    elif move in ("same", "relative") and delta is not None and abs(delta) <= 3:
        tier = "green"
    else:
        tier = "yellow"
    start, end = _energy(track_a), _energy(track_b)
    if start is not None and end is not None and start != end:
        parts.append("Energy lift" if end > start else "Energy dip")
    return {"tier": tier, "camelot_move": move, "bpm_delta": delta, "reason": " · ".join(parts)}


def _energy_fit(candidate: Mapping[str, Any], playing: Optional[Mapping[str, Any]],
                phase: PhaseState) -> Optional[float]:
    candidate_energy = _energy(candidate)
    if candidate_energy is None or phase.energy_target is None:
        return None
    target_fit = max(0.0, 1.0 - abs(candidate_energy - phase.energy_target) / 0.6)
    if playing is None:
        return target_fit
    current_energy = _energy(playing)
    if current_energy is None:
        return target_fit
    desired_delta = {"warm_up": 0.12, "peak": 0.0, "last_dance": -0.12}.get(
        phase.energy_stage, 0.0
    )
    slope_fit = max(0.0, 1.0 - abs((candidate_energy - current_energy) - desired_delta) / 0.4)
    return target_fit * 0.5 + slope_fit * 0.5


def _markov_probability(identity: SongIdentity, playing_identity: Optional[SongIdentity],
                        context: SetlistContext) -> Optional[float]:
    if playing_identity is None:
        return None
    outgoing = context.played_next.get(playing_identity, {})
    if not outgoing:
        return None
    total = sum(max(0.0, _number(weight) or 0.0) for weight in outgoing.values())
    if total <= 0:
        return None
    weight = max(0.0, _number(outgoing.get(identity)) or 0.0)
    return weight / total if weight else 0.0


def score_candidate(
    identity: SongIdentity,
    track: Mapping[str, Any],
    context: SetlistContext,
    phase: PhaseState,
    settings: SetlistSettings,
    *,
    now_playing: Optional[Mapping[str, Any]],
    playing_identity: Optional[SongIdentity],
    must_play: bool,
    play_if_possible: bool,
    relevant_song_cue: bool,
    guest_requested: bool,
    floor_filler: bool,
    explain_song_cue: bool = True,
) -> Tuple[float, Tuple[str, ...]]:
    """Score one eligible track and return its human-readable reasons."""
    score, reasons, _ = score_candidate_with_terms(
        identity, track, context, phase, settings, now_playing=now_playing,
        playing_identity=playing_identity, must_play=must_play,
        play_if_possible=play_if_possible, relevant_song_cue=relevant_song_cue,
        guest_requested=guest_requested, floor_filler=floor_filler,
        explain_song_cue=explain_song_cue,
    )
    return score, reasons


def score_candidate_with_terms(
    identity: SongIdentity,
    track: Mapping[str, Any],
    context: SetlistContext,
    phase: PhaseState,
    settings: SetlistSettings,
    *,
    now_playing: Optional[Mapping[str, Any]],
    playing_identity: Optional[SongIdentity],
    must_play: bool,
    play_if_possible: bool,
    relevant_song_cue: bool,
    guest_requested: bool,
    floor_filler: bool,
    explain_song_cue: bool = True,
    tempo_stage: Optional[str] = None,
):
    """Score one eligible track and return its applied numeric terms and evidence."""
    score = 0.0
    reasons = []
    terms = []

    def add_term(factor, label, weight, fit, evidence=None):
        nonlocal score
        points = float(weight) * float(fit)
        score += points
        terms.append({
            "factor": factor, "label": label, "points": points,
            "weight": float(weight), "fit": float(fit), "evidence": evidence or {},
        })

    boosts = (
        (must_play, "must_play", settings.must_play_weight, "Must-play request"),
        (play_if_possible, "play_if_possible", settings.play_if_possible_weight,
         "Play-if-possible request"),
        (relevant_song_cue, "song_cue", settings.song_cue_weight,
         f"Song cue fits {phase.name.replace('_', ' ')}" if explain_song_cue else None),
        (guest_requested, "live_guest_request", settings.guest_request_weight, "Live guest request"),
        (floor_filler, "dj_memory_floor_filler", settings.floor_filler_weight,
         "DJ-memory floor-filler"),
    )
    for enabled, factor, weight, reason in boosts:
        if enabled:
            add_term(factor, reason or factor, weight, 1.0)
            if reason is not None:
                reasons.append(reason)

    playlist_count = context.curated_playlist_support.get(identity, 0)
    if playlist_count > 0:
        playlist_fit = min(1.0, 0.75 + 0.125 * (playlist_count - 1))
        add_term(
            "curated_playlist_presence", "DJ-curated CSV playlist support",
            settings.curated_playlist_weight, playlist_fit,
            {"matching_playlists": playlist_count, "fit": playlist_fit},
        )
        reasons.append("Included in DJ-curated CSV playlists")

    if now_playing is not None:
        transition_probability = _markov_probability(identity, playing_identity, context)
        if transition_probability is not None:
            add_term("played_next_memory", "Observed played-next memory",
                     settings.markov_weight, transition_probability,
                     {"probability": transition_probability})
            if transition_probability > 0:
                reasons.append("Played-next transition memory")

        playlist_outgoing = context.curated_playlist_next.get(playing_identity, {})
        playlist_total = sum(max(0.0, _number(value) or 0.0)
                             for value in playlist_outgoing.values())
        playlist_transition_count = max(
            0.0, _number(playlist_outgoing.get(identity)) or 0.0
        )
        if playlist_total > 0:
            playlist_transition_probability = playlist_transition_count / playlist_total
            add_term(
                "curated_playlist_sequence", "DJ-curated CSV sequence precedent",
                settings.curated_playlist_sequence_weight,
                playlist_transition_probability,
                {"probability": playlist_transition_probability},
            )
            if playlist_transition_count > 0:
                reasons.append("DJ-curated CSV sequence precedent")

        bpm_fit = _bpm_fit(track, now_playing, settings)
        if bpm_fit is not None:
            add_term("bpm", "BPM transition fit",
                     settings.bpm_weight * (2 * (1 - settings.bpm_key_balance)), bpm_fit,
                     {"candidate_bpm": _bpm(track), "playing_bpm": _bpm(now_playing),
                      "window_fraction": settings.bpm_window})
            reasons.append("BPM fits preferred transition window" if bpm_fit else
                           "BPM outside preferred window; still eligible")

        if settings.tempo_direction != "any" or settings.max_bpm_jump is not None:
            delta = _bpm_delta(now_playing, track)
            stage = tempo_stage or phase.energy_stage or context.energy_stage
            direction_fit = _tempo_fit(delta, settings.tempo_direction, stage)
            if direction_fit is not None:
                add_term("tempo_direction", "Tempo direction", 4, direction_fit,
                         {"bpm_delta": delta, "direction": settings.tempo_direction,
                          "energy_stage": stage})
            if _over_cap(delta, settings):
                add_term("max_bpm_jump", "Over BPM cap", 12, -1,
                         {"bpm_delta": delta, "max_bpm_jump": settings.max_bpm_jump})
                reasons.append("BPM jump exceeds preferred maximum")

        key_fit = _camelot_fit(track, now_playing, settings.harmonic_mode)
        if key_fit is not None:
            add_term("camelot_key", "Camelot key compatibility",
                     settings.camelot_weight * (2 * settings.bpm_key_balance), key_fit,
                     {"candidate_key": camelot_key(track), "playing_key": camelot_key(now_playing)})
            reasons.append("Camelot-compatible key" if key_fit else "No close Camelot key match")

        playing_genre, candidate_genre = _genre(now_playing), _genre(track)
        if playing_genre and candidate_genre:
            if playing_genre == candidate_genre:
                add_term("genre_continuity", "Genre continuity", settings.genre_continuity_weight,
                         1.0, {"candidate_genre": candidate_genre,
                               "playing_genre": playing_genre})
                reasons.append(f"Genre continuity: {candidate_genre}")
            else:
                add_term("genre_shift", "Genre shift", settings.genre_continuity_weight,
                         -0.25, {"candidate_genre": candidate_genre,
                                 "playing_genre": playing_genre})
                reasons.append(f"Genre shift: {playing_genre} to {candidate_genre}")

    energy_fit = _energy_fit(track, now_playing, phase)
    if energy_fit is not None:
        add_term("energy", "Energy target fit", settings.energy_slope_weight, energy_fit,
                 {"candidate_energy": _energy(track), "phase_target": phase.energy_target,
                  "energy_stage": phase.energy_stage,
                  "playing_energy": _energy(now_playing) if now_playing is not None else None})
        if phase.energy_stage:
            reasons.append(f"{phase.energy_stage.replace('_', ' ').title()} energy target")
        else:
            reasons.append("Energy fits phase target")

    if not reasons:
        reasons.append(f"Eligible local-library track for {phase.name.replace('_', ' ')} phase")
    return score, tuple(reasons), tuple(terms)

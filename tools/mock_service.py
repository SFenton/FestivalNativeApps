#!/usr/bin/env python3
"""Local, read-only Festival API fixture server for native device automation."""

from __future__ import annotations

import argparse
import base64
import binascii
import copy
import hashlib
import io
import json
import math
import re
import socket
import socketserver
import struct
import sys
import threading
import time
import zlib
from collections.abc import Callable
from functools import lru_cache
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

ROOT = Path(__file__).resolve().parents[1]
SYNC_FAULT_MODES = (
    "none", "flaky-500", "connection-reset", "timeout", "rate-limit",
    "service-unavailable", "captive-portal", "corrupt-sha", "truncated-image",
    "manifest-corrupt", "slow",
)
# Delay for the "slowpoke" account search, long enough for a UI test to see the
# global-search spinner, even on a slow CI simulator (issue #624). Below the app's
# 30 s request timeout.
SLOW_ACCOUNT_SEARCH_SECONDS = 8
ACCOUNT_SEARCH_HOLD_SECONDS = 75
ACCOUNT_SEARCH_KEEPALIVE_SECONDS = 5
# An abandoned notification journey must not hold service threads indefinitely.
NOTIFICATION_HOLD_LIMIT_SECONDS = 28
# `--song-leaderboard-paging` (issue #316): `fixture-pulse` Lead grows to four full
# 25-row pages; a page after the first waits this long, long enough for a UI test to
# see the reload spinner under a kept song header, and the last page fails with 500.
SONG_LEADERBOARD_PAGING_ENTRIES = 100
SLOW_SONG_LEADERBOARD_PAGE_SECONDS = 3
SONG_LEADERBOARD_JUMP_PAGE_SECONDS = 8
SONG_LEADERBOARD_JUMP_ACCOUNT = "fixture-page-jump"
SONG_LEADERBOARD_JUMP_NAME = "Fixture Jump"
SONG_LEADERBOARD_JUMP_RANK = 86
SONG_LEADERBOARD_JUMP_SCORE = 91_500
SONG_LEADERBOARD_JUMP_SEASON = 8
# Longest `/__fixture__/hold-paths` hold (issue #430): a held Paths read is answered when
# the test releases it or this many seconds after the hold began, so a test that dies
# mid-hold never leaves the listener stalling path reads. 240 s covers the CI runner's
# ×4 virtual-machine budget for a 60 s hold (#386: a 60 s hold expired mid-audit there).
PATH_HOLD_LIMIT_SECONDS = 240
# A held Paths read sends its status line and headers at once, then one body byte this
# often until released: the apps time out a request after 30 s without a byte (Apple
# `FestivalAPI.requestTimeout`), and a held switch's checks and audit outlasted that on
# the CI runner, so the sheet went offline mid-audit (#620).
PATH_HOLD_KEEPALIVE_SECONDS = 5.0
FAULT_SCENARIOS = (
    "paths-operational-no-pub-header",
    "backwards-pub-id-swr",
    "transient-commit-503-then-200",
    "scrape-freeze-rivals",
    "scrape-freeze-bands",
    "publication-rollover-staggered",
    "player-syncing-202",
    "service-down-503",
)


def load_fixture(name: str) -> tuple[dict, str]:
    """Decode exactly the fixture bytes whose startup hash is advertised.

    Args:
        name: Allowlisted JSON fixture basename without its extension.

    Returns:
        Parsed object and SHA-256 of the same bytes loaded into this process.

    Raises:
        ValueError: If a fixture is not a JSON object.
    """
    data = (ROOT / "contracts/fixtures" / f"{name}.json").read_bytes()
    value = json.loads(data)
    if not isinstance(value, dict):
        raise ValueError(f"Invalid {name} fixture object")
    return value, hashlib.sha256(data).hexdigest()


PUBLICATION, PUBLICATION_HASH = load_fixture("publication")
EMPTY_SONGS, EMPTY_SONGS_HASH = load_fixture("songs-empty")
DEMO_SONGS, DEMO_SONGS_HASH = load_fixture("songs-demo")
PATH_DEMO, PATH_DEMO_HASH = load_fixture("path-demo")
SHOP_DEMO, SHOP_DEMO_HASH = load_fixture("shop-demo")
PLAYER_DEMO, PLAYER_DEMO_HASH = load_fixture("player-demo")
PLAYER_RANK_HISTORY_DEMO, PLAYER_RANK_HISTORY_DEMO_HASH = load_fixture("player-rank-history-demo")
METADATA_EDGE, METADATA_EDGE_HASH = load_fixture("metadata-edge")
RIVALS_LIST_DEMO, RIVALS_LIST_DEMO_HASH = load_fixture("rivals-list-demo")
LEADERBOARD_RIVALS_DEMO, LEADERBOARD_RIVALS_DEMO_HASH = load_fixture("leaderboard-rivals-demo")
RIVAL_DETAIL_DEMO, RIVAL_DETAIL_DEMO_HASH = load_fixture("rival-detail-demo")
LEADERBOARD_RIVAL_DETAIL_DEMO, LEADERBOARD_RIVAL_DETAIL_DEMO_HASH = load_fixture(
    "leaderboard-rival-detail-demo"
)
ROLLOVER_PLAYER_2_LEAD_SCORE = 99_850
EDGE_SONG_ID = "fixture-marathon"
_edge_song = METADATA_EDGE["songs"]["songs"][0]
_edge_profile = METADATA_EDGE["player"]
_edge_score = _edge_profile["scores"][0]
_edge_entry = METADATA_EDGE["leaderboard"]["entries"][0]
if (
    METADATA_EDGE["songs"]["count"] != 1
    or METADATA_EDGE["shop"]["count"] != 1
    or _edge_song["songId"] != EDGE_SONG_ID
    or METADATA_EDGE["shop"]["songs"][0]["songId"] != EDGE_SONG_ID
    or METADATA_EDGE["shop"]["newSongs"] != [EDGE_SONG_ID]
    or _edge_profile["totalScores"] != 1
    or _edge_score["si"] != EDGE_SONG_ID
    or _edge_score["ins"] != "01"
    or METADATA_EDGE["leaderboard"]["songId"] != EDGE_SONG_ID
    or METADATA_EDGE["leaderboard"]["instrument"] != "Solo_Guitar"
    or METADATA_EDGE["leaderboard"]["totalEntries"] != _edge_score["te"]
    or _edge_profile["accountId"] != _edge_entry["accountId"]
    or _edge_profile["displayName"] != _edge_entry["displayName"]
    or any(
        _edge_score[key] != _edge_entry[field]
        for key, field in (
            ("sc", "score"), ("rk", "rank"), ("fc", "isFullCombo"),
            ("st", "stars"), ("sn", "season")
        )
    )
    or _edge_score["acc"] * 1_000 != _edge_entry["accuracy"]
):
    raise ValueError("Metadata edge profile, Shop and leaderboard fixtures disagree")
DRUMS_SCORE = next(
    (
        row for row in PLAYER_DEMO["profiles"]["fixture-player-2"]["scores"]
        if row["si"] == "fixture-pulse" and row["ins"] == "04"
    ),
    None,
)
if DRUMS_SCORE is None:
    raise ValueError("Selected-player Drums score fixture is missing")


def songs_sync_items(songs: list[dict]) -> list[dict]:
    """Project lossless synthetic Songs records into sync wire items."""
    result = []
    for song in songs:
        canonical = json.dumps(
            song, sort_keys=True, separators=(",", ":"), ensure_ascii=False
        ).encode()
        result.append({
            "songId": song["songId"],
            "sha256": hashlib.sha256(canonical).hexdigest(),
            "song": song,
        })
    return result


def websocket_frame(payload: bytes) -> bytes:
    """Encode one unmasked stdlib server-to-client RFC 6455 text frame."""
    if len(payload) > 1_024:
        raise ValueError("sync hint frame exceeds 1 KB")
    if len(payload) <= 125:
        header = bytes((0x81, len(payload)))
    else:
        header = bytes((0x81, 126)) + len(payload).to_bytes(2, "big")
    return header + payload


SOURCE_HASHES = {
    "tools/mock_service.py": hashlib.sha256(Path(__file__).resolve().read_bytes()).hexdigest(),
    "contracts/fixtures/publication.json": PUBLICATION_HASH,
    "contracts/fixtures/songs-empty.json": EMPTY_SONGS_HASH,
    "contracts/fixtures/songs-demo.json": DEMO_SONGS_HASH,
    "contracts/fixtures/path-demo.json": PATH_DEMO_HASH,
    "contracts/fixtures/shop-demo.json": SHOP_DEMO_HASH,
    "contracts/fixtures/player-demo.json": PLAYER_DEMO_HASH,
    "contracts/fixtures/player-rank-history-demo.json": PLAYER_RANK_HISTORY_DEMO_HASH,
    "contracts/fixtures/metadata-edge.json": METADATA_EDGE_HASH,
    "contracts/fixtures/rivals-list-demo.json": RIVALS_LIST_DEMO_HASH,
    "contracts/fixtures/leaderboard-rivals-demo.json": LEADERBOARD_RIVALS_DEMO_HASH,
    "contracts/fixtures/rival-detail-demo.json": RIVAL_DETAIL_DEMO_HASH,
    "contracts/fixtures/leaderboard-rival-detail-demo.json": LEADERBOARD_RIVAL_DETAIL_DEMO_HASH,
}
SONGS_ETAG = '"fst-fixture-songs-v1"'
EMPTY_ETAG = '"fst-fixture-empty-v1"'
SHOP_ETAG = '"fst-fixture-shop-v1"'
LEADERBOARD = re.compile(r"^/api/leaderboard/(fixture-[a-z0-9-]+)/([A-Za-z_]+)$")
SONG_BAND_LEADERBOARD = re.compile(r"^/api/leaderboard/(fixture-[a-z0-9-]+)/bands/([A-Za-z_]+)$")
SONG_BAND_LEADERBOARDS_ALL = re.compile(r"^/api/leaderboard/(fixture-[a-z0-9-]+)/bands/all$")
PLAYER = re.compile(r"^/api/player/(fixture-[a-z0-9-]+)$")
PLAYER_HISTORY = re.compile(r"^/api/player/(fixture-[a-z0-9-]+)/history$")
PLAYER_NOTIFICATIONS = re.compile(r"^/api/player/(fixture-[a-z0-9-]+)/notifications$")
# The account whose notification feed scrolls under the sheet's pinned title (#469).
NOTIFY_MANY_ACCOUNT = "fixture-notify-many"
NOTIFY_MANY_COUNT = 24
NOTIFY_VARIED_ACCOUNT = "fixture-notify-varied"
NOTIFY_VARIED_COUNT = 50
PLAYER_BANDS = re.compile(r"^/api/player/(fixture-[a-z0-9-]+)/bands$")
RANKINGS = re.compile(r"^/api/rankings/([A-Za-z_]+)$")
PLAYER_RANK_HISTORY = re.compile(r"^/api/rankings/([A-Za-z_]+)/(fixture-[a-z0-9-]+)/history$")
PLAYER_INSTRUMENT_RANKING = re.compile(r"^/api/rankings/([A-Za-z_]+)/(fixture-[a-z0-9-]+)$")
# `/api/rankings/combo?combo=` and its single-account read (issue #602). Dispatched before
# `PLAYER_INSTRUMENT_RANKING` / `RANKINGS`, whose instrument segment would match "combo".
COMBO_RANKINGS = re.compile(r"^/api/rankings/combo$")
PLAYER_COMBO_RANKING = re.compile(r"^/api/rankings/combo/(fixture-[a-z0-9-]+)$")
# Within-group combo bitmasks (bit = the instrument's index in the service order): any
# two or more of Lead/Bass/Drums/Vocals (bits 0-3), or Pro Lead + Pro Bass (bits 4-5).
COMBO_GROUP_MASKS = (0x0F, 0x30)
# The Compete "your rank" viewer (#370, #493): a Rivals viewer like `fixture-riv` (demo scenario) whose own
# instrument and combo rank reads say 45th of 60, outside every board's Top 5, so Compete appends its row.
OUTSIDE_VIEWER_ACCOUNT = "fixture-riv-ranked"
OUTSIDE_VIEWER_NAME = "Fixture Viewer"
OUTSIDE_VIEWER_RANK = 45
OUTSIDE_VIEWER_TOTAL = 60
BAND_RANKINGS = re.compile(r"^/api/rankings/bands/([A-Za-z_]+)$")
BAND_HISTORY = re.compile(r"^/api/rankings/bands/([A-Za-z_]+)/(fixture-[a-z0-9-]+)/history$")
BAND_SONGS = re.compile(r"^/api/rankings/bands/([A-Za-z_]+)/(fixture-[a-z0-9-]+)/songs$")
BAND_SONG_ROWS = re.compile(r"^/api/rankings/bands/([A-Za-z_]+)/(fixture-[a-z0-9:-]+)/song-rows$")
PATH_ARTIFACT = re.compile(
    r"^/api/paths/(fixture-[a-z0-9-]+)/([A-Za-z_]+)/([a-z]+)(/data)?$"
)
INSTRUMENTS = frozenset({
    "Solo_Guitar", "Solo_Bass", "Solo_Drums", "Solo_Vocals",
    "Solo_PeripheralGuitar", "Solo_PeripheralBass", "Solo_PeripheralVocals",
    "Solo_PeripheralCymbals", "Solo_PeripheralDrums",
})
BAND_TYPES = frozenset({"Band_Duets", "Band_Trios", "Band_Quad"})
DENSE_SUGGESTIONS_ACCOUNT = "fixture-suggestions-dense"
DENSE_SUGGESTIONS_SONG_COUNT = 108
# `--large-rankings`: enough synthetic rows for multi-page pagers (48 pages of 25).
LARGE_RANKINGS_ACCOUNTS = 1_200
LARGE_RANKINGS_TEAMS = 600
# `--large-rankings` also pads the fixture-pulse Duos song band board to three pages (scores stay positive).
LARGE_SONG_BAND_ENTRIES = 75
# `--large-catalogue`: synthetic songs spread over #, A–Z so lists scroll and the section
# index has every bucket; artwork reuses the generated fixture motifs.
_CATALOGUE_WORDS = (
    "Anthem", "Ballad", "Cascade", "Drift", "Echo", "Flare", "Glow", "Horizon", "Ignite",
    "Jubilee", "Kinetic", "Lumen", "Mirage", "Nova", "Orbit", "Prism", "Quartz", "Rhythm",
    "Signal", "Tempo", "Uplift", "Vortex", "Wave", "Xenon", "Yonder", "Zenith",
)


def _large_catalogue_songs() -> list[dict]:
    """Synthetic catalogue rows for `--large-catalogue` (original names and generated art).

    Returns:
        Four songs per letter A–Z plus four digit-leading titles, each with a stable
        `fixture-song-{n}` id, a varied year/difficulty spread and generated artwork.
    """
    titles = [f"{n} {word}" for n, word in zip((1, 7, 24, 99), ("Beat", "Nights", "Hours", "Lights"))]
    for word in _CATALOGUE_WORDS:
        titles += [f"{word} {suffix}" for suffix in ("Theory", "Run", "Signal", "Garden")]
    return [
        {
            "songId": f"fixture-song-{index}", "title": title,
            "artist": f"Synthetic Artist {index % 17 + 1}", "year": 2000 + index % 27,
            "pathArtifactGenerationId": "fixture-path-generation",
            "albumArt": f"/__fixture__/art/{'pulse' if index % 2 else 'orbit'}.png",
            "difficulty": {
                "guitar": index % 7, "bass": (index + 2) % 7,
                "drums": (index + 4) % 7, "vocals": (index + 1) % 7,
            },
        }
        for index, title in enumerate(titles, start=1)
    ]


LARGE_CATALOGUE_SONGS = _large_catalogue_songs()


def _dense_suggestions_songs(distinct_artwork: bool = False) -> list[dict]:
    """Give the large catalogue varied generated covers and staggered loopback arrivals.

    Returns:
        The large synthetic catalogue with either the original four cover motifs or
        one generated cover per song, plus bounded query delays.
    """
    motifs = ("pulse", "orbit", "white", "ice")
    return [
        {
            **song,
            "albumArt": (
                (
                    f"/__fixture__/art/suggestion-{index + 1}.png"
                    if distinct_artwork
                    else f"/__fixture__/art/{motifs[index % len(motifs)]}.png"
                ) +
                f"?delayMs={(index % 5) * 40}"
            ),
        }
        for index, song in enumerate(LARGE_CATALOGUE_SONGS)
    ]


def dense_suggestions_profile() -> dict:
    """Build one selected player with a production-shaped score index for Suggestions.

    Returns:
        A compact player wire body with 432 scores across 108 synthetic songs and
        all nine solo charts.
    """
    instrument_masks = (0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x100)
    scores = []
    for song_index, song in enumerate(LARGE_CATALOGUE_SONGS):
        for chart in range(4):
            rank = 1 + ((song_index * 31) + chart * 47) % 480
            full_combo = (song_index + chart) % 13 == 0
            scores.append({
                "si": song["songId"],
                "ins": f"{instrument_masks[(song_index + chart * 2) % len(instrument_masks)]:02x}",
                "sc": 100_000 if full_combo else 72_000 + ((song_index * 487) + chart * 213) % 27_900,
                "acc": 1000 if full_combo else 880 + ((song_index * 7) + chart * 11) % 115,
                "fc": full_combo,
                "st": 6 if full_combo else 3 + ((song_index + chart) % 3),
                "dif": 2 + ((song_index + chart) % 5),
                "sn": 9 - ((song_index + chart) % 3),
                "pct": rank / 500,
                "rk": rank,
                "te": 500,
            })
    return {
        "accountId": DENSE_SUGGESTIONS_ACCOUNT,
        "displayName": "Dense Suggestions Player",
        "totalScores": len(scores),
        "scores": scores,
    }


# `--long-titles`: `fixture-pulse` (scrollable Song Detail, Lead and Duos boards) with a
# title wider than any navigation bar, so pinned-title width journeys can measure it.
LONG_TITLE = (
    "Fixture Pulse: An Extraordinarily Long Synthetic Encore Title "
    "That Keeps Going Well Past Any Navigation Bar"
)
LONG_ROW_NAME = (
    "Synthetic Player With An Extraordinarily Long Display Name "
    "That Fills Every Available Row Column"
)


def _with_long_row_text(value, *, titles: bool = True):
    """Copy a synthetic response and widen its visible row strings.

    Args:
        value: Fixture JSON object.
        titles: Also replace title fields (catalogue, rival songs and notifications).

    Returns:
        A deep copy with synthetic long display names and optional long titles.
    """
    result = copy.deepcopy(value)
    pending = [result]
    while pending:
        item = pending.pop()
        if isinstance(item, dict):
            if isinstance(item.get("displayName"), str):
                item["displayName"] = LONG_ROW_NAME
            if titles and isinstance(item.get("title"), str):
                item["title"] = LONG_TITLE
            pending.extend(item.values())
        elif isinstance(item, list):
            pending.extend(item)
    return result


def _ranking_entry(rank: int, account_id: str, display_name: str) -> dict:
    """One deterministic `/api/rankings/{instrument}` row for the UX-test fixtures.

    Args:
        rank: 1-based rank; also seeds every metric's numeric spread.
        account_id: Fixture player id (reuse a `player-demo` id to let a rankings
            row navigate to a real profile).
        display_name: Row's display name.

    Returns:
        A JSON-ready `AccountRankingEntry` object.
    """
    return {
        "accountId": account_id, "displayName": display_name,
        "songsPlayed": 40 - rank, "totalChartedSongs": 50,
        "coverage": 0.8, "rawSkillRating": max(0.001, 0.05 - rank * 0.01),
        "adjustedSkillRating": max(0.001, 0.05 - rank * 0.01), "adjustedSkillRank": rank,
        "weightedRating": max(0.001, 0.06 - rank * 0.01), "weightedRank": rank,
        "fcRate": max(0.1, 0.6 - rank * 0.1), "fcRateRank": rank,
        "totalScore": max(1_000, 90_000_000 - rank * 1_000_000 if rank <= 80 else 10_000_000 - rank * 5_000), "totalScoreRank": rank,
        "maxScorePercent": max(0.5, 0.99 - rank * 0.02), "maxScorePercentRank": rank,
        "avgAccuracy": max(500_000, 990_000 - rank * 1_000), "fullComboCount": max(0, 20 - rank),
        "avgStars": 4.9, "bestRank": 1, "avgRank": float(rank),
    }


def _combo_ranking_entry(rank: int, account_id: str, display_name: str) -> dict:
    """One deterministic `/api/rankings/combo` row, in the live wire shape (2026-10-10).

    Args:
        rank: 1-based rank for the requested metric; also seeds the values.
        account_id: Fixture player id.
        display_name: Row's display name.

    Returns:
        A JSON-ready `ComboRankingEntry` object.
    """
    songs = max(1, 80 - rank)
    full_combos = max(0, min(songs, 30 - rank))
    return {
        "rank": rank, "accountId": account_id, "displayName": display_name,
        "adjustedRating": max(0.001, 0.05 - rank * 0.01),
        "weightedRating": max(0.001, 0.06 - rank * 0.01),
        "fcRate": full_combos / songs, "totalScore": max(1_000, 180_000_000 - rank * 2_000_000),
        "maxScorePercent": max(0.5, 0.98 - rank * 0.02), "songsPlayed": songs,
        "totalChartedSongs": 100, "fullComboCount": full_combos,
        "computedAt": "2026-10-10T00:00:00Z",
    }


def _combo_id_status(combo: str) -> int | None:
    """Classify a combo id like `/api/rankings/combo` does.

    Args:
        combo: Lowercased hex bitmask from the `combo` query.

    Returns:
        None for a within-group combo of two or more instruments, 400 when it names fewer
        than two instruments (or is malformed) and 404 for a cross-group combo.
    """
    if not re.fullmatch(r"[0-9a-f]{2}", combo):
        return 400
    mask = int(combo, 16)
    if bin(mask).count("1") < 2:
        return 400
    return None if any(mask & group == mask for group in COMBO_GROUP_MASKS) else 404


def _band_ranking_entry(rank: int) -> dict:
    """One deterministic `/api/rankings/bands/{bandType}` row for the UX-test fixtures.

    Args:
        rank: 1-based rank; also seeds every metric's numeric spread.

    Returns:
        A JSON-ready `BandRankingEntry` object.
    """
    return {
        "bandId": f"fixture-band-{rank}", "teamKey": f"fixture-team-{rank}",
        "teamMembers": [
            {"accountId": f"fixture-band-{rank}-a", "displayName": f"Band {rank} Member A"},
            {"accountId": f"fixture-band-{rank}-b", "displayName": f"Band {rank} Member B"},
        ],
        "songsPlayed": 30 - rank, "totalChartedSongs": 50, "coverage": 0.6,
        "rawSkillRating": max(0.001, 0.04 - rank * 0.01),
        "adjustedSkillRating": max(0.001, 0.04 - rank * 0.01),
        "adjustedSkillRank": rank, "weightedRating": max(0.001, 0.05 - rank * 0.01),
        "weightedRank": rank,
        "fcRate": max(0.1, 0.4 - rank * 0.1), "fcRateRank": rank,
        "totalScore": max(1_000, 50_000_000 - rank * 500_000 if rank <= 90 else 5_000_000 - rank * 5_000), "totalScoreRank": rank,
        "avgAccuracy": max(500_000, 970_000 - rank * 1_000), "fullComboCount": max(0, 10 - rank),
        "avgStars": 4.5, "bestRank": 1, "avgRank": float(rank),
    }


def _band_detail(team_key: str, rank: int, band_type: str) -> dict:
    """One `selectedBandEntry` (`BandDetail`) for `GET /api/rankings/bands/{bandType}?teamKey=`.

    `fixture-team-1` (rank 1) carries one duets combo configuration; every other
    team has none, matching the live service's rarity of combo data.

    Args:
        team_key: Requested `teamKey`, echoed back.
        rank: 1-based rank; also seeds every metric's numeric spread.
        band_type: Requested band size, echoed back on the member instrument shape.

    Returns:
        A JSON-ready `BandDetail` object (richer member/config shape than a plain
        `BandRankingEntry` list row — the live service only attaches full instrument
        and combo detail to the single filtered `teamKey` match).
    """
    instruments_a = ["Solo_Guitar"]
    instruments_b = ["Solo_Bass"]
    return {
        "bandId": f"fixture-band-{rank}", "comboId": None, "teamKey": team_key,
        "members": [
            {
                "accountId": f"fixture-band-{rank}-a", "displayName": f"Band {rank} Member A",
                "instruments": instruments_a, "score": None, "accuracy": None,
                "isFullCombo": None, "stars": None, "difficulty": None, "season": None,
            },
            {
                "accountId": f"fixture-band-{rank}-b", "displayName": f"Band {rank} Member B",
                "instruments": instruments_b, "score": None, "accuracy": None,
                "isFullCombo": None, "stars": None, "difficulty": None, "season": None,
            },
        ],
        "configurations": [
            {
                "rawInstrumentCombo": "Solo_Guitar+Solo_Bass", "comboId": "guitar-bass",
                "instruments": ["Solo_Guitar", "Solo_Bass"],
                "assignmentKey": f"fixture-config-{rank}", "appearanceCount": 12,
                "memberInstruments": {
                    f"fixture-band-{rank}-a": "Solo_Guitar",
                    f"fixture-band-{rank}-b": "Solo_Bass",
                },
            },
        ] if rank == 1 else [],
        "songsPlayed": 30 - rank, "totalChartedSongs": 50, "coverage": 0.6,
        "rawSkillRating": 0.04 - rank * 0.01, "adjustedSkillRating": 0.04 - rank * 0.01,
        "adjustedSkillRank": rank, "weightedRating": 0.05 - rank * 0.01, "weightedRank": rank,
        "fcRate": max(0.1, 0.4 - rank * 0.1), "fcRateRank": rank,
        "totalScore": 50_000_000 - rank * 500_000, "totalScoreRank": rank,
        "avgAccuracy": 970_000 - rank * 1_000, "fullComboCount": max(0, 10 - rank),
        "avgStars": 4.5, "bestRank": 1, "avgRank": float(rank),
        "rawWeightedRating": 0.05 - rank * 0.01, "computedAt": "2024-01-05T00:00:00Z",
    }


def _player_band_entry(band_id: str, team_key: str, band_type: str, members: int) -> dict:
    """One `PlayerBandEntry` row for `GET /api/player/{accountId}/bands`.

    Args:
        band_id: Deterministic synthetic band identifier.
        team_key: Deterministic synthetic team roster key.
        band_type: Band size key (`Band_Duets`/`Band_Trios`/`Band_Quad`).
        members: Member count (2, 3 or 4) to match `band_type`.

    Returns:
        A JSON-ready `PlayerBandEntry` object.
    """
    instrument_cycle = ["Solo_Guitar", "Solo_Bass", "Solo_Drums", "Solo_Vocals"]
    return {
        "bandId": band_id, "teamKey": team_key, "bandType": band_type,
        "appearanceCount": 12, "members": [
            {
                "accountId": f"{team_key}-{index}", "displayName": f"{team_key} Member {index}",
                "instruments": [instrument_cycle[index % len(instrument_cycle)]],
                "score": None, "accuracy": None, "isFullCombo": None,
                "stars": None, "difficulty": None, "season": None,
            }
            for index in range(members)
        ],
    }


def _band_search_member(account_id: str, name: str, instrument: str) -> dict:
    """One `PlayerBandMemberDto` inside a band-search result.

    Args:
        account_id: Synthetic account identifier.
        name: Synthetic display name.
        instrument: Charted instrument key.

    Returns:
        A JSON-ready member object.
    """
    return {"accountId": account_id, "displayName": name, "instruments": [instrument]}


# `GET /api/bands/search` candidates (issue #320): `fixture-team-1`/`-2` resolve on the
# band-profile board, so a tapped result opens a band page.
BAND_SEARCH_CANDIDATES = (
    {
        "bandId": "fixture-band-1", "teamKey": "fixture-team-1", "bandType": "Band_Duets",
        "appearanceCount": 12, "members": [
            _band_search_member("fixture-player-1", "Fixture Player 1", "Solo_Guitar"),
            _band_search_member("fixture-player-2", "Fixture Player 2", "Solo_Bass"),
        ],
    },
    {
        "bandId": "fixture-band-2", "teamKey": "fixture-team-2", "bandType": "Band_Trios",
        "appearanceCount": 4, "members": [
            _band_search_member("fixture-player-1", "Fixture Player 1", "Solo_Drums"),
            _band_search_member("fixture-syncing", "Syncing Player", "Solo_Vocals"),
            _band_search_member("fixture-empty", "Empty Player", "Solo_Guitar"),
        ],
    },
)


def _song_band_leaderboard_entry(rank: int, band_type: str) -> dict:
    """One `SongBandLeaderboardEntry` row for `GET /api/leaderboard/{songId}/bands/{bandType}`.

    Args:
        rank: 1-based rank; also selects the reused `fixture-team-{rank}` roster.
        band_type: Requested band size, echoed back.

    Returns:
        A JSON-ready `SongBandLeaderboardEntry` object.
    """
    return {
        "bandId": f"fixture-band-{rank}", "bandType": band_type,
        "teamKey": f"fixture-team-{rank}", "comboId": None,
        "members": [
            {
                "accountId": f"fixture-band-{rank}-a", "displayName": f"Band {rank} Member A",
                "instruments": ["Solo_Guitar"], "score": 95_000 - rank * 500,
                "accuracy": 970_000, "isFullCombo": rank == 1, "stars": 5,
                "difficulty": 4, "season": 10,
            },
            {
                "accountId": f"fixture-band-{rank}-b", "displayName": f"Band {rank} Member B",
                "instruments": ["Solo_Bass"], "score": 94_500 - rank * 500,
                "accuracy": 960_000, "isFullCombo": rank == 1, "stars": 5,
                "difficulty": 4, "season": 10,
            },
        ],
        "score": 95_000 - rank * 500, "rank": rank, "accuracy": 965_000,
        "isFullCombo": rank == 1, "stars": 5, "season": 10, "difficulty": 4,
        "percentile": 0.1 * rank, "endTime": None,
    }


# The selected fixture player's Duos band on `fixture-pulse`: rank 29, so it is
# appended after Song Detail's preview and sits on page 2 of the 25-row full board,
# exercising the footer's jump and open states (issues #306, #307).
SELECTED_SONG_BAND_RANK = 29


def _selected_song_band_entry(account_id: str | None, band_type: str) -> dict | None:
    """The `selectedPlayerEntry` band of a `fixture-player-*` account.

    Args:
        account_id: Optional selected player from the `accountId` query (its band's
            first member).
        band_type: Requested band size, echoed back.

    Returns:
        A rank-29 `SongBandLeaderboardEntry` with that player's band identity, or None
        for a missing or non-fixture player.
    """
    if not account_id or not account_id.startswith("fixture-player-"):
        return None
    selected = _song_band_leaderboard_entry(SELECTED_SONG_BAND_RANK, band_type)
    selected["members"][0]["accountId"] = account_id
    selected["members"][0]["displayName"] = RIVAL_DISPLAY_NAMES.get(account_id, account_id)
    selected["bandId"] = f"fixture-band-{account_id}"
    selected["teamKey"] = f"fixture-team-{account_id}"
    return selected


def _dense_song_band_entries(band_type: str) -> list[dict]:
    """Return one full synthetic board with a complete roster for its band size."""
    from random import Random

    size = {"Band_Duets": 2, "Band_Trios": 3, "Band_Quad": 4}[band_type]
    instruments = sorted(INSTRUMENTS)
    lineup = Random(31 + size)
    rows = []
    for rank in range(1, 26):
        entry = _song_band_leaderboard_entry(rank, band_type)
        key = f"fixture-dense-{size}-{rank}"
        members = [
            {**entry["members"][0], "accountId": f"{key}-{i}", "displayName": f"Fixture Member {rank} {i + 1}",
             "instruments": lineup.sample(instruments, 2 if (rank + i) % 4 == 0 else 1),
             "score": 94_500 - 350 * (rank - 1) - 100 * i}
            for i in range(size)
        ]
        rows.append({**entry, "bandId": key, "teamKey": key, "members": members,
                     "score": sum(member["score"] for member in members)})
    return rows


def _song_band_leaderboards_all(song_id: str, top: int, account_id: str | None, *, dense: bool = False) -> dict:
    """Song Detail's band previews for `GET /api/leaderboard/{songId}/bands/all`.

    `fixture-pulse` has two Duos rows; every other size and song is empty. A
    `fixture-player-*` `accountId` adds that player's rank-29 Duos band as the
    `selectedPlayerEntry`, exercising the appended highlighted row.

    Args:
        song_id: Requested fixture song.
        top: Rows per band size (1-50).
        account_id: Optional selected player from the `accountId` query.
        dense: Use all three populated synthetic boards for the anonymous rendering workload.

    Returns:
        A JSON-ready `{songId, showLeaderboardEntryTotals, bands}` object.
    """
    bands = []
    for band_type in ("Band_Duets", "Band_Trios", "Band_Quad"):
        rows = ([_song_band_leaderboard_entry(rank, band_type) for rank in (1, 2)]
                if song_id == "fixture-pulse" and band_type == "Band_Duets" else [])
        if dense:
            rows = _dense_song_band_entries(band_type)
        selected = _selected_song_band_entry(account_id, band_type) if rows and not dense else None
        entries = rows[:top]
        bands.append({
            "bandType": band_type, "count": len(entries),
            "totalEntries": SELECTED_SONG_BAND_RANK if selected else len(rows),
            "localEntries": SELECTED_SONG_BAND_RANK if selected else len(rows),
            "entries": entries, "selectedPlayerEntry": selected, "selectedBandEntry": None,
        })
    return {"songId": song_id, "showLeaderboardEntryTotals": False, "bands": bands}


# Rivals/Compete: `RivalsEndpoints.cs`/`LeaderboardRivalsEndpoints.cs` reads
# (see `.agents/pages/rivals/ios.md`). The selected player's own accountId
# selects a scenario (`-empty`/`-503` suffix); the rival id is echoed back
# verbatim so Find Rival / deep-link journeys see a consistent identity.
RIVALS_LIST = re.compile(r"^/api/player/(fixture-[a-z0-9-]+)/rivals/([A-Za-z0-9_]+)$")
RIVALS_DETAIL = re.compile(
    r"^/api/player/(fixture-[a-z0-9-]+)/rivals/([A-Za-z0-9_]+)/([A-Za-z0-9]+)$"
)
LEADERBOARD_RIVALS_LIST = re.compile(
    r"^/api/player/(fixture-[a-z0-9-]+)/leaderboard-rivals/([A-Za-z_]+)$"
)
LEADERBOARD_RIVALS_DETAIL = re.compile(
    r"^/api/player/(fixture-[a-z0-9-]+)/leaderboard-rivals/([A-Za-z_]+)/([A-Za-z0-9]+)$"
)
RIVAL_DISPLAY_NAMES = {
    "fixture-player-1": "Fixture Player 1",
    "fixture-player-2": "Fixture Player 2",
    "fixture-cpp": "C++",
}

#: `Retry-After` (seconds) of every Rivals freeze 503 (`-503`, `-frozen`). Sized for the slow
#: CI runner: `RivalDetailFrozenAccessibilityJourneyTests` must finish each launch's checks,
#: audit and Retry Now tap before the first automatic retry reloads the state; at 30 s it
#: reloaded mid-check and XCUI lost Retry Now (#699). Above half the 300 s backoff cap, so a
#: tap's backed-off countdown (300 s) reads higher than any first countdown.
RIVALS_FREEZE_RETRY_AFTER = 240

#: Rival the `-frozen` scenario's `/rivals/all` samples describe (#95, #444).
FROZEN_RIVAL_ID = "frozenrival9"
FROZEN_RIVAL_NAME = "Rival Nine"


def _frozen_rivals_all(account_id: str) -> dict:
    """Build `GET /api/player/{id}/rivals/all` for the `-frozen` scenario.

    While the service publishes, rival detail reads answer 503 and the app rebuilds
    the comparison from these precomputed samples (`RivalDetailFallback`). Rival Nine
    shares Fixture Pulse on Lead and Bass (so the Lead+Bass combo `03` lists one song
    twice) and Fixture Orbit on Lead, as `RivalDetailAccessibilityTests` hosts it.

    Args:
        account_id: The selected (viewing) player.

    Returns:
        A `RivalsAllResponse` wire body (`s` indexes `songs`, `i` is the instrument).
    """
    return {
        "accountId": account_id,
        "songs": ["fixture-pulse", "fixture-orbit"],
        "combos": [{"combo": "03", "above": [{
            "accountId": FROZEN_RIVAL_ID, "displayName": FROZEN_RIVAL_NAME, "direction": "above",
            "sharedSongCount": 3, "aheadCount": 1, "behindCount": 2, "rivalScore": 1.0,
            "samples": [
                {"s": 0, "i": "Solo_Guitar", "ur": 10, "rr": 11, "us": 900, "rs": 890},
                {"s": 0, "i": "Solo_Bass", "ur": 12, "rr": 10, "us": 800, "rs": 850},
                {"s": 1, "i": "Solo_Guitar", "ur": 3, "rr": 20, "us": 990, "rs": 700},
            ],
        }], "below": []}],
    }



def _multi_instrument_history(account_id: str) -> dict:
    """Build `fixture-pulse` history on three instruments for `fixture-history-multi`.

    Lead has eight rows (more than one chart page on a phone), Bass two and Drums
    three ending in a 100% full combo, so switching instruments changes whether the
    pager and the gold legend are needed. Accuracy uses the wire's ten-thousandths of
    a percent scale.

    Args:
        account_id: The requested fixture account.

    Returns:
        A `GET /api/player/{accountId}/history` body.
    """
    plan = {
        "Solo_Guitar": [(610000, 921000), (655000, 934000), (700000, 948000), (742000, 955500),
                        (768000, 962000), (801000, 971000), (826000, 979500), (850000, 991200)],
        "Solo_Bass": [(540000, 902000), (612000, 937500)],
        "Solo_Drums": [(580000, 915000), (690000, 958000), (781000, 1000000)],
    }
    rows = []
    for instrument, scores in plan.items():
        previous = None
        for day, (score, accuracy) in enumerate(scores, start=1):
            stamp = f"2024-02-{day:02d}T00:00:00Z"
            rows.append({
                "songId": "fixture-pulse", "instrument": instrument,
                "oldScore": previous, "newScore": score,
                "oldRank": None, "newRank": 20 - day, "accuracy": accuracy,
                "isFullCombo": accuracy == 1000000, "stars": 5 if accuracy >= 950000 else 4,
                "season": 40, "scoreAchievedAt": stamp, "changedAt": stamp,
            })
            previous = score
    rows.reverse()
    return {"accountId": account_id, "count": len(rows), "history": rows}

def _rivals_scenario(account_id: str) -> str:
    """Select a Rivals/Compete fixture scenario from the viewing player's own id.

    Args:
        account_id: Path segment naming the selected (viewing) player.

    Returns:
        `"empty"` (no rivals/shared songs yet), `"unavailable"` (503, matching
        the live service's scrape-window freeze, including `/rivals/all`),
        `"frozen"` (only the detail reads answer the freeze's 503; lists and
        `/rivals/all` answer, #95) or `"demo"` (populated).
    """
    if account_id.endswith("-empty"):
        return "empty"
    if account_id.endswith("-503"):
        return "unavailable"
    if account_id.endswith("-frozen"):
        return "frozen"
    return "demo"


def _rivals_list_body(token: str, scenario: str) -> dict:
    """Build a `GET /api/player/{id}/rivals/{token}` (or combo) body."""
    if scenario == "empty":
        return {"combo": token, "above": [], "below": []}
    return {**RIVALS_LIST_DEMO, "combo": token}


def _leaderboard_rivals_body(instrument: str, rank_by: str, scenario: str) -> dict:
    """Build a `GET /api/player/{id}/leaderboard-rivals/{instrument}` body."""
    if scenario == "empty":
        return {
            "instrument": instrument, "rankBy": rank_by, "userRank": None,
            "above": [], "below": [],
        }
    return {**LEADERBOARD_RIVALS_DEMO, "instrument": instrument, "rankBy": rank_by}


def _rival_detail_body(token: str, rival_id: str, scenario: str) -> dict:
    """Build a `GET /api/player/{id}/rivals/{token}/{rivalId}` (or combo) body."""
    display_name = RIVAL_DISPLAY_NAMES.get(rival_id)
    if scenario == "empty":
        return {
            "rival": {"accountId": rival_id, "displayName": display_name},
            "combo": token, "source": None, "totalSongs": 0,
            "offset": 0, "limit": 50, "sort": "closest",
            "songs": [], "songsToCompete": [], "yourExclusiveSongs": [],
        }
    return {
        **RIVAL_DETAIL_DEMO,
        "rival": {
            "accountId": rival_id,
            "displayName": display_name or RIVAL_DETAIL_DEMO["rival"]["displayName"],
        },
        "combo": token,
    }


def _leaderboard_rival_detail_body(
    instrument: str, rank_by: str, rival_id: str, scenario: str
) -> dict:
    """Build a `GET /api/player/{id}/leaderboard-rivals/{instrument}/{rivalId}` body."""
    display_name = RIVAL_DISPLAY_NAMES.get(rival_id)
    if scenario == "empty":
        return {
            "rival": {"accountId": rival_id, "displayName": display_name},
            "instrument": instrument, "rankBy": rank_by, "totalSongs": 0,
            "sort": "closest", "songs": [], "songsToCompete": [], "yourExclusiveSongs": [],
        }
    return {
        **LEADERBOARD_RIVAL_DETAIL_DEMO,
        "rival": {
            "accountId": rival_id,
            "displayName": display_name or LEADERBOARD_RIVAL_DETAIL_DEMO["rival"]["displayName"],
        },
        "instrument": instrument, "rankBy": rank_by,
    }


#: Synthetic ``GET /api/service-info`` (contract 2 subset, idle worker, not frozen) for the
#: Settings Service Info card; shape follows ``FSTService/Api/HealthEndpoints.cs``.
# Fixture feedback job IDs (32 lowercase hex, as the service issues them).
FEEDBACK_FILED_JOB = "0" * 31 + "1"
FEEDBACK_FAILED_JOB = "f" * 32
#: A title containing ``fixture-slow`` (issue #634) answers its upload after
#: ``FEEDBACK_SLOW_UPLOAD_S`` and reports ``processing`` for its first
#: ``FEEDBACK_SLOW_READS`` status reads, so journeys can see both busy stages.
#: Four reads (about 8 s of filing at the apps' 2 s poll) outlast a slow CI
#: runner's checks of the sending stage (#662: two closed the sheet under them).
FEEDBACK_SLOW_JOB = "0" * 31 + "2"
FEEDBACK_SLOW_UPLOAD_S = 2.0
# The with-media journey reads the live progress bar and Stop before filing.
FEEDBACK_SLOW_MEDIA_UPLOAD_S = 5.0
FEEDBACK_SLOW_READS = 4
_feedback_slow_reads = 0
_feedback_slow_lock = threading.Lock()

SERVICE_INFO_IDLE = {
    "contractVersion": 2,
    "lastCompletedUpdate": {
        "scrapeId": 1, "startedAt": "2026-01-01T11:30:00Z", "completedAt": "2026-01-01T11:55:00Z",
        "publishedAt": "2026-01-01T12:00:00.0000000Z",
    },
    "currentUpdate": {"status": "idle", "startedAt": None, "phase": None, "subOperation": None},
    "activeScrapeId": None,
    "publishedScrapeId": 1,
    "publication": {
        "publishedScrapeId": 1, "publishedAt": "2026-01-01T12:00:00.0000000Z",
        "publicReadsFrozen": False, "frozenAt": None, "frozenScrapeId": None, "freezeReason": None,
    },
    "workerStatus": {"workerKey": "fixture-worker", "status": "online", "rawStatus": "idle"},
    "nextScheduledUpdateAt": None,
}

#: Opt-in ``--service-info-discovery`` body: an update in the registered-band discovery
#: phase with per-pass lookup counts (``attemptProgress``), for Settings captures.
SERVICE_INFO_DISCOVERY = {
    **SERVICE_INFO_IDLE,
    "currentUpdate": {
        "status": "updating", "scrapeId": 2, "operationId": "fixture-op-2",
        "startedAt": "2026-01-02T12:00:00Z", "phase": "PostScrape", "subOperation": None,
        "phaseId": "post.registered_player_band_discovery", "subphaseId": None,
        "phasePlanVersion": "fixture", "phaseOrdinal": 5, "phaseAttempt": 1,
        "unitsKind": "accounts", "unitsCompleted": 1240, "unitsTotal": 5000,
        "unitsTotalFinal": True, "phasePercent": 24.8,
        "attemptProgress": {
            "schemaVersion": 1, "attemptedThisPass": 1310, "retryableUnavailableThisPass": 70,
        },
        "lastProgressAt": "2026-01-02T12:10:00Z",
    },
    "activeScrapeId": 2,
    "workerStatus": {"workerKey": "fixture-worker", "status": "online", "rawStatus": "updating"},
}


class FixtureServer(ThreadingHTTPServer):
    """Isolate mock publication and query evidence within one loopback listener."""

    # socketserver's default listen backlog is 5; pages that fan out many parallel
    # reads (Leaderboards/Rivals cards) overflowed it on Windows and saw resets.
    request_queue_size = 128
    daemon_threads = True

    def server_bind(self) -> None:
        """Bind without ``HTTPServer``'s reverse DNS lookup of the loopback host.

        ``HTTPServer.server_bind`` calls ``socket.getfqdn``, which stalls on hosted macOS
        runners before the ready line prints (#441 ``apple-ci``); a loopback fixture needs
        no host name.
        """
        socketserver.TCPServer.server_bind(self)
        host, port = self.server_address[:2]
        self.server_name = str(host)
        self.server_port = port

    def __init__(
        self, address: tuple[str, int], handler: type[BaseHTTPRequestHandler],
        *, unpinned: bool = False, rollover_on_read: int | None = None,
        rollover_on_command: bool = False,
        mismatched_shop_rollover: bool = False,
        fail_first_white_catalogue: bool = False,
        stop_after_first_songs: bool = False,
        stop_after_first_score: bool = False,
        stop_after_first_shop: bool = False,
        metadata_edge: bool = False,
        large_rankings: bool = False,
        large_catalogue: bool = False,
        long_titles: bool = False,
        long_row_text: bool = False,
        service_info_discovery: bool = False,
        shop_dense: bool = False,
        dense_suggestions: bool = False,
        distinct_suggestions_art: bool = False,
        song_leaderboard_paging: bool = False,
        song_leaderboard_jump: bool = False,
        dense_song_detail: bool = False,
        sync: str = "enabled",
        songs_sync: bool = False,
        sync_fault: str = "none",
        scenario: str | None = None,
    ) -> None:
        """Create a deterministic, bounded service fixture.

        Args:
            address: Loopback host and port.
            handler: Allowlisted HTTP request handler.
            unpinned: Omit response publication headers like an unfrozen service.
            rollover_on_read: First publication GET that advances generation 7 to 8.
            rollover_on_command: Advance once only after an explicit test-only GET.
            mismatched_shop_rollover: Pinned new Shop/profile with a failed new Songs read.
            fail_first_white_catalogue: Fail one white-art catalogue read, then recover.
            stop_after_first_songs: Stop this mock listener after its first successful Songs read.
            stop_after_first_score: Stop after the first successful full 25-row chart read.
            stop_after_first_shop: Stop after one Shop feed and explicit visual acknowledgement.
            metadata_edge: Publish one isolated long-title, score and Shop contract.
            large_rankings: Pad account/band rankings with synthetic `fixture-rank-{n}` /
                `fixture-team-{n}` rows so pagers have many pages; ranks 1–3 are unchanged.
            large_catalogue: Append 108 synthetic `fixture-song-{n}` songs (#, A–Z) to the
                demo catalogue; their Lead charts serve the generic fixture leaderboard.
            long_titles: Retitle `fixture-pulse` with ``LONG_TITLE`` (wider than any bar).
            long_row_text: Widen synthetic song, player and rival row text for truncation captures.
            service_info_discovery: Serve ``SERVICE_INFO_DISCOVERY`` (an update in the
                registered-band discovery phase) instead of the idle Service Info body.
            shop_dense: Add a third synthetic Shop offer for grid-density measurement.
            dense_suggestions: Stagger four generated cover variants across the large
                catalogue for selected-player Suggestions scroll and decode probes.
            distinct_suggestions_art: Give every dense Suggestions song its own
                deterministic generated PNG cache key and artwork pixels.
            song_leaderboard_paging: Give `fixture-pulse` Lead four full pages, delay every
                page after the first by ``SLOW_SONG_LEADERBOARD_PAGE_SECONDS`` and fail the
                last one with 500 (issue #316 paging journeys).
            song_leaderboard_jump: A different four-page Lead board with a selected
                player on a delayed, successful page 4 and different column widths on page 1.
            dense_song_detail: Populate all nine charts and three band sizes on `fixture-pulse`.
            sync: Public sync fixture mode.
            songs_sync: Include the opt-in versioned Songs domain and hint socket.
            sync_fault: Initial sync fault-injection mode.
            scenario: Optional runtime fault-injection scenario (also settable by POST).
        """
        if scenario is not None and scenario not in FAULT_SCENARIOS:
            raise ValueError(f"Unknown fixture scenario: {scenario}")
        if metadata_edge and (
            unpinned or rollover_on_read is not None or rollover_on_command
            or mismatched_shop_rollover
            or fail_first_white_catalogue
            or stop_after_first_songs or stop_after_first_score or stop_after_first_shop
        ):
            raise ValueError("Metadata edge fixture must remain publication-pinned and persistent")
        if mismatched_shop_rollover and not rollover_on_command:
            raise ValueError("Mismatched Shop rollover needs an explicit command")
        if rollover_on_command and (
            unpinned == mismatched_shop_rollover
            or rollover_on_read is not None or fail_first_white_catalogue
            or stop_after_first_songs or stop_after_first_score or stop_after_first_shop
        ):
            raise ValueError("Command rollover needs its own persistent fixture mode")
        self.unpinned = unpinned
        self.metadata_edge = metadata_edge
        self.large_rankings = large_rankings
        self.large_catalogue = large_catalogue
        self.long_titles = long_titles
        self.long_row_text = long_row_text
        self.service_info_discovery = service_info_discovery
        self.shop_dense = shop_dense
        self.dense_suggestions = dense_suggestions
        self.distinct_suggestions_art = distinct_suggestions_art
        self.song_leaderboard_paging = song_leaderboard_paging
        self.song_leaderboard_jump = song_leaderboard_jump
        self.dense_song_detail = dense_song_detail
        self.songs_sync = songs_sync
        if sync not in {"enabled", "missing", "partial", "unavailable", "delta"}:
            raise ValueError("Invalid sync fixture mode")
        if sync_fault not in SYNC_FAULT_MODES:
            raise ValueError("Invalid sync fault mode")
        self.sync_mode = sync
        self._sync_fault = {
            "mode": sync_fault, "target": "all", "failCount": 1,
            "failEvery": 0, "retryAfter": 60, "delayMs": 0, "itemIndex": 0,
            "matchedRequests": 0, "failedRequests": 0,
        }
        self._scenario = scenario
        self.rollover_on_read = rollover_on_read
        self.rollover_on_command = rollover_on_command
        self.mismatched_shop_rollover = mismatched_shop_rollover
        self._rollover_unchanged = False
        self.source_hashes = SOURCE_HASHES.copy()
        self.options = {
            "unpinned": unpinned,
            "rolloverOnRead": rollover_on_read,
            "rolloverOnCommand": rollover_on_command,
            "mismatchedShopRollover": mismatched_shop_rollover,
            "failFirstWhiteCatalogue": fail_first_white_catalogue,
            "stopAfterFirstSongs": stop_after_first_songs,
            "stopAfterFirstScore": stop_after_first_score,
            "stopAfterFirstShop": stop_after_first_shop,
            "metadataEdge": metadata_edge,
            "largeRankings": large_rankings,
            "largeCatalogue": large_catalogue,
            "longTitles": long_titles,
            "longRowText": long_row_text,
            "serviceInfoDiscovery": service_info_discovery,
            "shopDense": shop_dense,
            "denseSuggestions": dense_suggestions,
            "distinctSuggestionsArt": distinct_suggestions_art,
            "songLeaderboardPaging": song_leaderboard_paging,
            "songLeaderboardJump": song_leaderboard_jump,
            "denseSongDetail": dense_song_detail,
            "sync": sync,
            "songsSync": songs_sync,
            "syncFault": sync_fault,
            "scenario": scenario,
        }
        self._publication_reads = 0
        self._publication_id = (
            8 if scenario in {
                "backwards-pub-id-swr", "publication-rollover-staggered",
            } else 7
        )
        self._last_score_query: dict | None = None
        self._last_full_score_query: dict | None = None
        self._syncing_profile_reads = 0
        self._fail_first_white_catalogue = fail_first_white_catalogue
        self._stop_after_first_songs = stop_after_first_songs
        self._stop_after_first_score = stop_after_first_score
        self._stop_after_first_shop = stop_after_first_shop
        self._shop_read_succeeded = False
        self._publication_join_reads: dict[str, int | None] = {
            "shop": None, "player": None, "failedSongs": None,
        }
        self._lock = threading.Lock()
        self._sync_revision = 1
        self._songs_revision = 1
        self._sync_epoch = "k3f9x"
        self._sync_requests: list[str] = []
        self._sync_items: list[dict] = []
        self._sync_changes: list[tuple[int, str, str]] = []
        self._sync_objects: dict[str, bytes] = {}
        self._songs_items = copy.deepcopy(DEMO_SONGS["songs"])
        self._songs_changes: list[tuple[int, str, str]] = []
        self._sync_ws_clients: list[socket.socket] = []
        self._sync_hint_seq = 0
        for song, motif in zip(DEMO_SONGS["songs"][:2], ("pulse", "orbit")):
            data = fixture_artwork(motif)
            sha = hashlib.sha256(data).hexdigest()
            self._sync_items.append({
                "songId": song["songId"],
                "raw": song["albumArt"],
                "sha256": sha,
                "bytes": len(data),
                "contentType": "image/png",
                "url": f"/api/sync/artwork/{sha}",
            })
            self._sync_objects[sha] = data
        self._refresh_test_reads = {"songs": 0, "lead": 0, "bandDetail": 0}
        self._path_hold = threading.Condition(self._lock)
        self._notification_hold = threading.Condition(self._lock)
        self._notification_phase = "fail"
        self._account_search_hold = threading.Condition(self._lock)
        self._account_search_held = False
        self._account_search_waiting = 0
        self._shop_ready = threading.Event()
        self._shop_ready.set()
        self._songs_ready = threading.Event()
        self._songs_ready.set()
        self.suggestions_ready = threading.Event()
        self.suggestions_ready.set()
        self.band_rankings_ready = threading.Event()
        self.band_rankings_ready.set()
        self._empty_band_ready = threading.Event()
        self._empty_band_ready.set()
        self.full_rankings_ready = {
            key: threading.Event() for key in (
                ("Solo_Guitar", 1, 25), ("Solo_Guitar", 2, 25), ("Solo_Drums", 1, 25), ("Solo_Guitar", 1, 10)
            )
        }
        for ready in self.full_rankings_ready.values():
            ready.set()
        self.song_rivals_ready = {
            account: threading.Event() for account in ("fixture-riv", "fixture-riv-503")
        }
        for ready in self.song_rivals_ready.values():
            ready.set()
        self.rivals_retry_reads: dict[str, int] = {}
        self._band_search_frozen = False
        self._path_hold_until = 0.0
        self._path_hold_form: str | None = None
        self._path_hold_waiting = 0
        self._fault_reads: dict[str, int] = {}
        self._api_error_mode = "none"
        self._api_error_min_version = "99.0.0"
        super().__init__(address, handler)

    def api_error_state(self) -> dict:
        """Return the active structured action-error fault configuration."""
        with self._lock:
            return {
                "mode": self._api_error_mode,
                "minAppVersion": self._api_error_min_version,
            }

    def configure_api_error(self, query: dict[str, list[str]]) -> dict:
        """Configure synthetic structured action errors for /api/* test runs."""
        if set(query) - {"mode", "minAppVersion"}:
            raise ValueError("api_error_query")
        modes = query.get("mode", ["none"])
        mins = query.get("minAppVersion", ["99.0.0"])
        if len(modes) != 1 or modes[0] not in ("none", "update-app", "unexpected"):
            raise ValueError("api_error_mode")
        if len(mins) != 1 or not re.fullmatch(r"\d{1,9}(\.\d{1,9}){0,3}", mins[0]):
            raise ValueError("api_error_min_version")
        with self._lock:
            self._api_error_mode = modes[0]
            self._api_error_min_version = mins[0]
            return {
                "mode": self._api_error_mode,
                "minAppVersion": self._api_error_min_version,
            }

    def record_request(self, path: str, full_path: str | None = None) -> None:
        """Record a local request path and query for zero-network fixture assertions."""
        with self._lock:
            self._sync_requests.append((path, full_path or path))

    def requests(self, prefix: str = "") -> dict:
        """Return request counts matching one exact path prefix."""
        with self._lock:
            matched = [
                (path, full)
                for path, full in self._sync_requests
                if path.startswith(prefix)
            ]
            return {
                "prefix": prefix,
                "count": len(matched),
                "paths": [path for path, _ in matched],
                "urls": [full for _, full in matched],
            }

    def reset_requests(self) -> dict:
        """Clear only request evidence, not catalogue or sync state."""
        with self._lock:
            self._sync_requests = []
        return {"reset": True}

    def sync_fault(self) -> dict:
        """Return a snapshot of the runtime sync fault configuration."""
        with self._lock:
            return {
                key: value for key, value in self._sync_fault.items()
                if key not in {"matchedRequests", "failedRequests"}
            }

    def configure_sync_fault(self, query: dict[str, list[str]]) -> dict:
        """Validate and replace the runtime Sync fault configuration."""
        allowed = {
            "mode", "target", "failCount", "failEvery", "retryAfter",
            "delayMs", "itemIndex",
        }
        if set(query) - allowed or any(len(values) != 1 for values in query.values()):
            raise ValueError("invalid sync fault query")
        values = {key: items[0] for key, items in query.items()}
        mode = values.get("mode", "none")
        target = values.get("target", "all")
        if mode not in SYNC_FAULT_MODES:
            raise ValueError("invalid sync fault mode")
        if target not in {"manifest", "artwork", "art", "all"}:
            raise ValueError("invalid sync fault target")
        integers = {}
        for key, ceiling in (
            ("failCount", 10_000), ("failEvery", 10_000),
            ("retryAfter", 300), ("delayMs", 120_000), ("itemIndex", 10_000),
        ):
            raw = values.get(key, str({
                "failCount": 1, "failEvery": 0, "retryAfter": 60,
                "delayMs": 0, "itemIndex": 0,
            }[key]))
            if not raw.isdigit() or int(raw) > ceiling:
                raise ValueError(f"invalid sync fault {key}")
            integers[key] = int(raw)
        with self._lock:
            self._sync_fault = {
                "mode": mode, "target": target, **integers,
                "matchedRequests": 0, "failedRequests": 0,
            }
            return {
                key: value for key, value in self._sync_fault.items()
                if key not in {"matchedRequests", "failedRequests"}
            }

    def consume_sync_fault(
        self, target: str, item_index: int | None = None
    ) -> dict | None:
        """Atomically decide whether this matching request receives a fault."""
        with self._lock:
            fault = self._sync_fault
            if fault["mode"] == "none":
                return None
            if fault["target"] not in {"all", target}:
                return None
            if target != "manifest" and fault["itemIndex"] != item_index:
                return None
            fault["matchedRequests"] += 1
            every = fault["failEvery"]
            if every and fault["matchedRequests"] % every:
                return None
            if fault["failCount"] and fault["failedRequests"] >= fault["failCount"]:
                return None
            fault["failedRequests"] += 1
            return fault.copy()

    def sync_cursor(self, domains: set[str] | None = None) -> str:
        """Build the client's opaque version-one composite cursor."""
        selected = {"artwork"} if domains is None else domains
        positions = {}
        if "artwork" in selected:
            positions["artwork"] = f"{self._sync_epoch}.{self._sync_revision}"
        if "songs" in selected and self.songs_sync:
            positions["songs"] = f"{self._sync_epoch}.{self._songs_revision}"
        raw = json.dumps(positions, separators=(",", ":")).encode()
        return "s1." + base64.urlsafe_b64encode(raw).decode().rstrip("=")

    def sync_item_index(self, sha: str) -> int:
        """Return the manifest position of one SHA-addressed artwork object."""
        with self._lock:
            return next((
                index for index, item in enumerate(self._sync_items)
                if item["sha256"] == sha
            ), 0)

    @staticmethod
    def sync_positions(cursor: str | None) -> dict[str, str]:
        """Parse string-valued cursor positions, treating malformed input as empty."""
        if not cursor or not cursor.startswith("s1."):
            return {}
        try:
            encoded = cursor[3:]
            padded = encoded + "=" * (-len(encoded) % 4)
            decoded = base64.b64decode(
                re.sub(r"[ \t\r\n]", "", padded), altchars=b"-_", validate=True
            )
            positions = json.loads(decoded)
            if isinstance(positions, dict):
                return {key: value for key, value in positions.items() if isinstance(value, str)}
        except (ValueError, TypeError, UnicodeDecodeError, binascii.Error):
            pass
        return {}

    def sync_payload(
        self, app_version: str, cursor: str | None,
        domains: list[str] | None = None,
    ) -> dict:
        """Return the version-routed sync envelope at a cursor position."""
        with self._lock:
            parts = [int(part) for part in app_version.split(".")]
            if tuple((parts + [0] * 4)[:4]) < (0, 1, 0, 0):
                return {
                    "syncVersion": 1, "appVersion": app_version,
                    "cursor": "s1.e30", "domains": {},
                }
            requested = set(domains or ["artwork"])
            selected = requested & {"artwork"} | (
                {"songs"} if self.songs_sync and "songs" in requested else set()
            )
            echoed = self.sync_positions(cursor)
            reset = True
            revision = -1
            token = echoed.get("artwork")
            if token is not None:
                try:
                    epoch, revision_text = token.split(".")
                    if re.fullmatch(r"[+-]?[0-9]+", revision_text.strip()):
                        revision = int(revision_text)
                        reset = (
                            epoch != self._sync_epoch or revision < 0
                            or revision > self._sync_revision
                        )
                except ValueError:
                    reset = True
            items = list(self._sync_items)
            if self.sync_mode == "partial":
                items = items[:1]
            ready_count = len(items)
            removed = []
            if not reset:
                changes = {
                    song_id: kind for change_revision, song_id, kind in self._sync_changes
                    if change_revision > revision
                }
                items = [item for item in items if changes.get(item["songId"]) == "upsert"]
                removed = sorted(song_id for song_id, kind in changes.items() if kind == "remove")
            status = (
                "unavailable" if self.sync_mode == "unavailable"
                else "partial" if self.sync_mode == "partial"
                else "ready"
            )
            domain_payload = {}
            if "artwork" in selected:
                domain_payload["artwork"] = {
                    "schemaVersion": 1,
                    "status": status,
                    "position": f"{self._sync_epoch}.{self._sync_revision}",
                    "totalCount": len(self._sync_items),
                    "readyCount": ready_count,
                    "reset": reset or status == "unavailable",
                    "items": list(self._sync_items) if status == "unavailable" else items,
                    "removed": removed if status != "unavailable" else [],
                }
            if "songs" in selected:
                token = echoed.get("songs")
                songs_revision = -1
                songs_reset = True
                if token is not None:
                    try:
                        epoch, revision_text = token.split(".")
                        songs_revision = int(revision_text)
                        songs_reset = epoch != self._sync_epoch or not (
                            0 <= songs_revision <= self._songs_revision
                        )
                    except (ValueError, AttributeError):
                        pass
                songs_items = []
                for song in self._songs_items:
                    canonical = json.dumps(
                        song, sort_keys=True, separators=(",", ":"),
                        ensure_ascii=False,
                    ).encode()
                    songs_items.append({
                        "songId": song["songId"],
                        "sha256": hashlib.sha256(canonical).hexdigest(),
                        "song": song,
                    })
                if not songs_reset:
                    changes = {
                        song_id: kind
                        for change_revision, song_id, kind in self._songs_changes
                        if change_revision > songs_revision
                    }
                    songs_items = [
                        item for item in songs_items
                        if changes.get(item["songId"]) == "upsert"
                    ]
                    songs_removed = sorted(
                        song_id for song_id, kind in changes.items()
                        if kind == "remove"
                    )
                else:
                    songs_removed = []
                all_items = {
                    item["songId"]: item["sha256"]
                    for item in songs_sync_items(self._songs_items)
                }
                digest = hashlib.sha256("".join(
                    f"{song_id}\t{all_items[song_id]}\n"
                    for song_id in sorted(all_items, key=lambda value: value.encode())
                ).encode()).hexdigest()
                domain_payload["songs"] = {
                    "schemaVersion": 1,
                    "status": "ready",
                    "position": f"{self._sync_epoch}.{self._songs_revision}",
                    "publicationId": self._publication_id,
                    "currentSeason": DEMO_SONGS.get("currentSeason"),
                    "totalCount": len(self._songs_items),
                    "manifestDigest": digest,
                    "reset": songs_reset,
                    "items": songs_items,
                    "removed": songs_removed,
                }
            cursor_domains = selected | ({
                domain for domain in echoed
                if domain not in selected and domain in {"artwork", "songs"}
            } if domains is not None else set())
            positions = {
                domain: position for domain, position in echoed.items()
                if domain in cursor_domains
            }
            positions.update({
                domain: (
                    f"{self._sync_epoch}.{self._sync_revision}"
                    if domain == "artwork"
                    else f"{self._sync_epoch}.{self._songs_revision}"
                )
                for domain in selected
            })
            encoded_cursor = "s1." + base64.urlsafe_b64encode(json.dumps(
                positions, separators=(",", ":")
            ).encode()).decode().rstrip("=")
            return {
                "syncVersion": 1,
                "appVersion": app_version,
                "cursor": encoded_cursor,
                "domains": domain_payload,
            }

    def sync_object(self, sha: str) -> bytes | None:
        """Resolve one currently mirrored SHA object."""
        with self._lock:
            return self._sync_objects.get(sha)

    def mutate_sync(self, action: str = "upsert") -> dict:
        """Upsert a same-raw replacement or remove the first song."""
        with self._lock:
            self._sync_revision += 1
            original = self._sync_items[0]
            if action == "remove":
                removed = self._sync_items.pop(0)
                self._sync_changes.append((self._sync_revision, removed["songId"], "remove"))
                return {
                    "revision": self._sync_revision,
                    "removed": removed["songId"],
                }
            data = self._sync_objects[original["sha256"]] + bytes([0])
            sha = hashlib.sha256(data).hexdigest()
            self._sync_objects[sha] = data
            updated = {
                **original,
                "sha256": sha,
                "bytes": len(data),
                "url": f"/api/sync/artwork/{sha}",
            }
            self._sync_items[0] = updated
            self._sync_changes.append((self._sync_revision, updated["songId"], "upsert"))
            return {"revision": self._sync_revision, "item": updated}

    def mutate_songs_sync(self, action: str = "upsert") -> dict:
        """Mutate the opt-in Songs snapshot and broadcast one songs hint."""
        if not self.songs_sync:
            raise ValueError("songs_sync_disabled")
        with self._lock:
            self._songs_revision += 1
            if action == "remove":
                song = self._songs_items.pop(0)
                self._songs_changes.append(
                    (self._songs_revision, song["songId"], "remove")
                )
                result = {
                    "revision": self._songs_revision,
                    "removed": song["songId"],
                }
            else:
                song = copy.deepcopy(self._songs_items[0])
                suffix = "" if " (Synced)" in song["title"] else " (Synced)"
                song["title"] = song["title"].removesuffix(" (Synced)") + suffix
                self._songs_items[0] = song
                self._songs_changes.append(
                    (self._songs_revision, song["songId"], "upsert")
                )
                result = {
                    "revision": self._songs_revision,
                    "item": songs_sync_items([song])[0],
                }
        self.broadcast_sync_hint(["songs"])
        return result

    def sync_hint_payload(
        self, kind: str = "sync_changed", changed: list[str] | None = None
    ) -> dict:
        """Build one bounded full-state operational sync hint."""
        with self._lock:
            self._sync_hint_seq += 1
            domains = {
                "artwork": f"{self._sync_epoch}.{self._sync_revision}",
            }
            if self.songs_sync:
                domains["songs"] = f"{self._sync_epoch}.{self._songs_revision}"
            payload = {
                "type": kind,
                "v": 1,
                "seq": self._sync_hint_seq,
                "publicationId": self._publication_id,
                "domains": domains,
                "spreadMs": 0,
            }
            if kind == "sync_changed":
                payload["changed"] = changed or ["songs" if self.songs_sync else "artwork"]
            return payload

    def register_sync_ws(self, client: socket.socket) -> dict:
        """Register one receive-only client and return its hello frame."""
        with self._lock:
            self._sync_ws_clients.append(client)
        return self.sync_hint_payload("sync_hello")

    def broadcast_sync_hint(self, changed: list[str]) -> dict:
        """Best-effort broadcast with one bounded frame per connected client."""
        payload = self.sync_hint_payload(changed=changed)
        data = websocket_frame(json.dumps(
            payload, separators=(",", ":")
        ).encode())
        dead: list[socket.socket] = []
        with self._lock:
            clients = list(self._sync_ws_clients)
        for client in clients:
            try:
                client.sendall(data)
            except OSError:
                dead.append(client)
        if dead:
            with self._lock:
                self._sync_ws_clients = [
                    client for client in self._sync_ws_clients if client not in dead
                ]
                for client in dead:
                    try:
                        client.close()
                    except OSError:
                        pass
        return payload

    def sync_ws_connections(self) -> int:
        """Return the current bounded connection count."""
        with self._lock:
            return len(self._sync_ws_clients)

    def unregister_sync_ws(self, client: socket.socket) -> None:
        """Remove one closed receive-only socket."""
        with self._lock:
            self._sync_ws_clients = [
                active for active in self._sync_ws_clients if active is not client
            ]

    def refresh_test_reads(self, key: str | None = None) -> dict[str, int]:
        """Record a targeted public read, or return counts for local refresh tests."""
        with self._lock:
            if key is not None:
                self._refresh_test_reads[key] += 1
            return self._refresh_test_reads.copy()

    @property
    def scenario(self) -> str | None:
        """Return the active fault-injection scenario."""
        with self._lock:
            return self._scenario

    def set_scenario(self, scenario: str | None) -> dict:
        """Set one fault scenario and reset its per-path counters.

        Args:
            scenario: Allowlisted scenario, or None to restore normal fixture behavior.

        Returns:
            The coherent active scenario state.
        """
        if scenario is not None and scenario not in FAULT_SCENARIOS:
            raise ValueError("unknown_scenario")
        with self._lock:
            self._scenario = scenario
            self._fault_reads.clear()
            if scenario == "publication-rollover-staggered":
                self._publication_id = 8
            elif scenario == "backwards-pub-id-swr":
                self._publication_id = 8
            self.options["scenario"] = scenario
            return {"scenario": scenario, "publicationId": self._publication_id}

    def consume_fault_read(self, path: str) -> int:
        """Increment and return the request count for one scenario path."""
        with self._lock:
            count = self._fault_reads.get(path, 0) + 1
            self._fault_reads[path] = count
            return count

    def record_rivals_retry_read(self, scope: str) -> None:
        """Count one read in the failure fixture, independent of the hold."""
        with self._lock:
            self.rivals_retry_reads[scope] = self.rivals_retry_reads.get(scope, 0) + 1

    def get_rivals_retry_reads(self) -> dict[str, int]:
        """Return a coherent copy of the failure fixture's request counts."""
        with self._lock:
            return self.rivals_retry_reads.copy()

    def set_notification_phase(self, phase: str) -> None:
        """Release or hold only the synthetic notification retry account."""
        with self._notification_hold:
            self._notification_phase = phase
            self._notification_hold.notify_all()

    def notification_recovers(self) -> bool:
        """Wait for the journey to choose failure or recovery, failing on timeout."""
        with self._notification_hold:
            self._notification_hold.wait_for(
                lambda: self._notification_phase != "hold", timeout=NOTIFICATION_HOLD_LIMIT_SECONDS,
            )
            return self._notification_phase == "recover"

    def account_search_hold(self, held: bool | None = None) -> dict:
        """Set or read the gate for the fixture's single held search term."""
        with self._account_search_hold:
            if held is not None:
                self._account_search_held = held
                self._account_search_hold.notify_all()
            return {"held": self._account_search_held, "waiting": self._account_search_waiting}

    def wait_for_account_search(self, keepalive: Callable[[], None]) -> bool:
        """Report release or expiry, ticking the pending response outside the lock."""
        deadline = time.monotonic() + ACCOUNT_SEARCH_HOLD_SECONDS
        with self._account_search_hold:
            self._account_search_waiting += 1
        try:
            while True:
                with self._account_search_hold:
                    remaining = deadline - time.monotonic()
                    if self._account_search_hold.wait_for(
                        lambda: not self._account_search_held,
                        timeout=max(0, min(remaining, ACCOUNT_SEARCH_KEEPALIVE_SECONDS)),
                    ):
                        return True
                    if time.monotonic() >= deadline:
                        return False
                keepalive()
        finally:
            with self._account_search_hold:
                self._account_search_waiting -= 1

    def set_shop_held(self, held: bool) -> None:
        """Hold only fixture Shop reads until the test has observed the spinner."""
        if held:
            self._shop_ready.clear()
        else:
            self._shop_ready.set()

    def wait_for_shop(self) -> bool:
        """Return false on an unreleased hold instead of leaving a request hanging."""
        return self._shop_ready.wait(timeout=25)

    def set_songs_held(self, held: bool) -> None:
        """Hold fixture Songs reads until the test has observed the spinner."""
        if held:
            self._songs_ready.clear()
        else:
            self._songs_ready.set()

    def wait_for_songs(self) -> bool:
        """Return false on an unreleased hold instead of leaving a request hanging."""
        return self._songs_ready.wait(timeout=25)

    def set_empty_band_held(self, held: bool) -> None:
        """Hold only the synthetic empty band's index until the journey releases it."""
        if held:
            self._empty_band_ready.clear()
        else:
            self._empty_band_ready.set()

    def wait_for_empty_band(self) -> bool:
        """Bound an abandoned empty-band hold below the client's idle timeout."""
        return self._empty_band_ready.wait(timeout=25)

    def set_band_search_frozen(self, frozen: bool) -> None:
        """Freeze only the synthetic recovery query, without affecting other reads."""
        with self._lock:
            self._band_search_frozen = frozen

    def band_search_frozen(self) -> bool:
        """Return whether the synthetic recovery query should still fail."""
        with self._lock:
            return self._band_search_frozen

    @property
    def publication_id(self) -> int:
        """Return the fixture generation without advancing the read counter."""
        with self._lock:
            return self._publication_id

    def publication(self) -> dict:
        """Advance on the configured publication GET and return its wire object."""
        with self._lock:
            self._publication_reads += 1
            if self.rollover_on_read and self._publication_reads >= self.rollover_on_read:
                self._publication_id = 8
            identifier = self._publication_id
        return {
            **PUBLICATION,
            "publicationId": identifier,
            "publishedScrapeId": 42 if identifier == 7 else 43,
            "readyForPinning": not self.unpinned and self._scenario != "backwards-pub-id-swr",
            "pinningEnabled": not self.unpinned and self._scenario != "backwards-pub-id-swr",
        }

    def advance_publication(self, *, unchanged: bool = False) -> bool:
        """Move one dedicated local fixture from seven to eight exactly once.

        Args:
            unchanged: Keep the Songs demo payload byte-identical at publication 8.

        Returns:
            True only for a command-enabled, previously unadvanced listener.
        """
        with self._lock:
            if not self.rollover_on_command or self._publication_id != 7:
                return False
            self._publication_id = 8
            self._rollover_unchanged = unchanged
            return True

    @property
    def rollover_unchanged(self) -> bool:
        """Return whether the command rollover intentionally kept Songs unchanged."""
        with self._lock:
            return self._rollover_unchanged

    def hold_paths(self, seconds: int, form: str | None = None) -> dict:
        """Hold Paths artifact reads for up to `seconds`, or release them with 0.

        Args:
            seconds: Hold length, 0 to ``PATH_HOLD_LIMIT_SECONDS``; 0 answers held reads now.
            form: ``image`` or ``data`` to hold only that form's reads (issue #649: one
                Side by Side pane loads while the other waits), or None for every read.

        Returns:
            The hold's status (see ``path_hold_status``).
        """
        with self._path_hold:
            self._path_hold_until = time.monotonic() + seconds if seconds else 0.0
            self._path_hold_form = form if seconds else None
            self._path_hold.notify_all()
            return self._path_hold_status_locked()

    def path_hold_status(self) -> dict:
        """Return whether Paths reads are held and how many are waiting.

        Returns:
            ``{"held": bool, "waiting": int}``.
        """
        with self._path_hold:
            return self._path_hold_status_locked()

    def _path_hold_status_locked(self) -> dict:
        """Status body; the caller holds the lock."""
        return {
            "held": time.monotonic() < self._path_hold_until,
            "waiting": self._path_hold_waiting,
        }

    def _path_hold_applies_locked(self, form: str) -> bool:
        """Whether the hold lasts and covers `form`; the caller holds the lock."""
        return (time.monotonic() < self._path_hold_until
                and self._path_hold_form in (None, form))

    def path_hold_active(self, form: str) -> bool:
        """Return whether a Paths read of `form` (``image`` or ``data``) arriving now would be held."""
        with self._path_hold:
            return self._path_hold_applies_locked(form)

    def wait_for_path_release(self, form: str, keepalive: Callable[[], None] | None = None) -> None:
        """Block one Paths read while a hold covering its form lasts (returns at once without one).

        Args:
            form: The read's form, ``image`` or ``data``.
            keepalive: Called every ``PATH_HOLD_KEEPALIVE_SECONDS`` while held, outside
                the lock, so the read's connection never goes idle.
        """
        with self._path_hold:
            if not self._path_hold_applies_locked(form):
                return
            self._path_hold_waiting += 1
        try:
            while True:
                with self._path_hold:
                    remaining = self._path_hold_until - time.monotonic()
                    if remaining <= 0 or not self._path_hold_applies_locked(form):
                        return
                    self._path_hold.wait(timeout=min(remaining, PATH_HOLD_KEEPALIVE_SECONDS))
                    if not self._path_hold_applies_locked(form):
                        return
                if keepalive:
                    keepalive()
        finally:
            with self._path_hold:
                self._path_hold_waiting -= 1

    def record_score_query(self, top: int, offset: int, leeway: float | None) -> None:
        """Retain only validated synthetic query numbers, never account identifiers.

        Args:
            top: Bounded page size.
            offset: Nonnegative score-row offset.
            leeway: Optional score tolerance sent by the native Settings control.
        """
        with self._lock:
            self._last_score_query = {"top": top, "offset": offset, "leeway": leeway}
            if top == 25:
                self._last_full_score_query = self._last_score_query

    def last_score_query(self) -> dict | None:
        """Return the last validated mock score request, if any."""
        with self._lock:
            return self._last_score_query

    def last_full_score_query(self) -> dict | None:
        """Return only the most recent full chart query, ignoring ten-row previews."""
        with self._lock:
            return self._last_full_score_query

    def record_syncing_profile_read(self) -> None:
        """Count a validated GET for the synthetic syncing profile."""
        with self._lock:
            self._syncing_profile_reads += 1

    def syncing_profile_reads(self) -> int:
        """Return the number of synthetic syncing-profile reads."""
        with self._lock:
            return self._syncing_profile_reads

    def should_fail_white_catalogue(self) -> bool:
        """Consume one configured white-art 503 without advancing publication.

        Returns:
            True exactly once per listener when that synthetic failure is enabled.
        """
        with self._lock:
            should_fail = self._fail_first_white_catalogue
            self._fail_first_white_catalogue = False
            return should_fail

    def should_stop_after_songs(self) -> bool:
        """Consume the configured one-shot simulated connectivity loss.

        Returns:
            True only after the first successful catalogue read on this listener.
        """
        with self._lock:
            should_stop = self._stop_after_first_songs
            self._stop_after_first_songs = False
            return should_stop

    def should_stop_after_score(self, top: int) -> bool:
        """Consume one full page, not a ten-row Detail preview, before disconnecting.

        Args:
            top: Validated number of chart rows requested.

        Returns:
            True only after the first successful 25-row chart on this listener.
        """
        if top != 25:
            return False
        with self._lock:
            should_stop = self._stop_after_first_score
            self._stop_after_first_score = False
            return should_stop

    def record_shop_read(self) -> None:
        """Arm a visual-confirmed connection loss after one valid Shop feed."""
        with self._lock:
            self._shop_read_succeeded = True
            if self.mismatched_shop_rollover:
                self._publication_join_reads["shop"] = self._publication_id

    def record_publication_join_read(self, kind: str) -> None:
        """Record only allowlisted generation numbers in the dedicated fixture.

        Args:
            kind: Successful player read or failed new Songs read.

        Raises:
            ValueError: On an unrelated listener or unrecognized diagnostic.
        """
        if not self.mismatched_shop_rollover or kind not in ("player", "failedSongs"):
            raise ValueError("Invalid publication-join diagnostic")
        with self._lock:
            self._publication_join_reads[kind] = self._publication_id

    def publication_join_reads(self) -> dict[str, int | None]:
        """Return sanitized generation-only read evidence for the local XCTest.

        Returns:
            Latest Shop/player/failed-Songs generation, with no account or song IDs.
        """
        with self._lock:
            return self._publication_join_reads.copy()

    def acknowledge_visible_shop(self) -> bool:
        """Stop only after the test has seen the loaded offer and artwork.

        Returns:
            True once for the first validated Shop feed, never before it.
        """
        with self._lock:
            if self._stop_after_first_shop and self._shop_read_succeeded:
                self._stop_after_first_shop = False
                return True
            return False


def fixture_png(width: int, height: int, rows: list[bytes]) -> bytes:
    """Encode original synthetic RGBA pixels without writing a file.

    Args:
        width: PNG pixel width.
        height: PNG pixel height.
        rows: Filter-prefixed RGBA rows generated by an allowlisted fixture.

    Returns:
        One complete PNG with ImageIO-compatible dimensions and CRCs.
    """
    def chunk(kind: bytes, data: bytes) -> bytes:
        """Serialize a PNG chunk with its length and CRC.

        Args:
            kind: Four-byte chunk marker.
            data: The chunk's raw bytes.

        Returns:
            Serialized chunk length, marker, payload and checksum.
        """
        return struct.pack(">I", len(data)) + kind + data + struct.pack(
            ">I", zlib.crc32(kind + data) & 0xFFFFFFFF
        )

    header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(
        b"IDAT", zlib.compress(b"".join(rows), 9)
    ) + chunk(b"IEND", b"")


@lru_cache(maxsize=4)
def fixture_artwork(name: str) -> bytes:
    """Generate original, deterministic PNG artwork without bundled album art.

    Args:
        name: One of the synthetic fixture artwork identifiers.

    Returns:
        128-by-128 RGBA PNG bytes for a branded motif or a light cover.

    Raises:
        ValueError: For names not in the fixture allowlist.
    """
    if name not in ("pulse", "orbit", "white", "ice"):
        raise ValueError(f"Unknown fixture artwork: {name}")
    rows = []
    for y in range(128):
        row = bytearray(b"\x00")
        for x in range(128):
            if name == "white":
                row.extend((255, 255, 255, 255))
            elif name == "ice":
                row.extend((216, 240, 255, 255))
            else:
                accent = ((x + y) // 16) % 2 if name == "pulse" else ((x - y) // 18) % 2
                row.extend((26 + 20 * accent, 8 + (x * 55 // 127), 48 + (y * 70 // 127), 255))
        rows.append(bytes(row))

    return fixture_png(128, 128, rows)


@lru_cache(maxsize=DENSE_SUGGESTIONS_SONG_COUNT)
def fixture_suggestions_artwork(index: int) -> bytes:
    """Generate one distinct synthetic Suggestions cover.

    Args:
        index: One-based synthetic song cover index.

    Returns:
        A 128-by-128 RGBA PNG with stable, original geometric pixels.

    Raises:
        ValueError: For an index outside the bounded dense Suggestions catalogue.
    """
    if not 1 <= index <= DENSE_SUGGESTIONS_SONG_COUNT:
        raise ValueError(f"Unknown Suggestions fixture artwork: {index}")
    rows = []
    for y in range(128):
        row = bytearray(b"\x00")
        for x in range(128):
            ring = (x - 20 - index % 17) ** 2 + (y - 108 + index % 29) ** 2
            stripe = ((x * (index % 11 + 2) + y * (index % 7 + 1)) // 19) % 3
            pixel = (
                18 + ((index * 37 + x * 2) % 112),
                22 + ((index * 19 + y * 3 + stripe * 21) % 96),
                38 + ((index * 53 + x + y) % 118),
                255,
            )
            if 90**2 <= ring <= 96**2:
                pixel = (244, 184 + index % 54, 74 + index % 31, 255)
            elif stripe == 0 and (x + index) % 23 < 3:
                pixel = (80 + index % 80, 190 + index % 44, 226 + index % 29, 255)
            row.extend(pixel)
        rows.append(bytes(row))
    return fixture_png(128, 128, rows)


@lru_cache(maxsize=2)
def fixture_path_image(difficulty: str) -> bytes:
    """Paint a tall synthetic chart with original lines and activation bands.

    Args:
        difficulty: One of the fixture's two generated path levels.

    Returns:
        A 256-by-960 PNG without licensed album art or note-chart content.

    Raises:
        ValueError: For a path difficulty without a generated fixture.
    """
    if difficulty not in ("hard", "expert"):
        raise ValueError(f"Unknown fixture path difficulty: {difficulty}")
    rows: list[bytes] = []
    for y in range(960):
        row = bytearray(b"\x00")
        for x in range(256):
            active = 270 <= y <= 355 or 630 <= y <= 720
            accent = (x % 44 <= 2 and x < 226) or y % 96 <= 2
            if active and accent:
                pixel = (242, 181, 68, 255)
            elif accent:
                pixel = (69, 137, 231, 255)
            else:
                pixel = (22, 32 if difficulty == "expert" else 44, 56, 255)
            row.extend(pixel)
        rows.append(bytes(row))
    return fixture_png(256, 960, rows)


class FixtureHandler(BaseHTTPRequestHandler):
    """Serve a tiny allowlist, never proxy requests or perform side effects."""

    @property
    def fixture(self) -> FixtureServer:
        """Require the configured loopback server, not a fallback global fixture."""
        if not isinstance(self.server, FixtureServer):
            raise RuntimeError("FixtureHandler requires a FixtureServer")
        return self.server

    def end_headers(self) -> None:
        """Advertise ``Connection: close`` on every response.

        The stdlib server speaks HTTP/1.0 and closes each connection; without the
        explicit header .NET's HttpClient intermittently tries to reuse the socket
        and fails with WSAECONNABORTED (seen by the Windows lanes).
        """
        self.send_header("Connection", "close")
        self.close_connection = True
        super().end_headers()

    def _json(self, status: int, payload: dict | None, *, etag: str | None = None) -> None:
        """Write a bounded JSON response and explicit publication metadata.

        Args:
            status: HTTP response status.
            payload: JSON object to encode, or None for a bodyless 304.
            etag: Entity tag on the synthetic catalogue endpoint.

        Returns:
            None; bytes are written to the local response stream.
        """
        data = json.dumps(payload, separators=(",", ":")).encode() if payload is not None else b""
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        scenario = self.fixture.scenario
        operational_path = urlsplit(self.path).path.startswith("/api/paths/")
        if not self.fixture.unpinned and not (
            scenario == "paths-operational-no-pub-header" and operational_path
        ):
            publication_id = (
                max(1, self.fixture.publication_id - 1)
                if scenario == "backwards-pub-id-swr"
                   and urlsplit(self.path).path != "/api/publication"
                else self.fixture.publication_id
            )
            self.send_header("X-FST-Publication-Id", str(publication_id))
        if etag:
            self.send_header("ETag", etag)
        self.end_headers()
        if data:
            self.wfile.write(data)

    def _art(
        self, name: str, delay_ms: int = 0, suggestions_index: int | None = None
    ) -> None:
        """Serve artwork generated in memory without saving a cold-launch cache.

        Args:
            name: Valid fixture artwork identifier.
            delay_ms: Bounded local-only arrival delay.
            suggestions_index: Distinct dense-Suggestions cover number, if applicable.

        Returns:
            None; the PNG response is written to the local socket.
        """
        data = (
            fixture_suggestions_artwork(suggestions_index)
            if suggestions_index is not None
            else fixture_artwork(name)
        )
        item_index = suggestions_index if suggestions_index is not None else (1 if name == "orbit" else 0)
        if self._respond_sync_fault("art", item_index, data, "image/png"):
            return
        if delay_ms:
            time.sleep(delay_ms / 1_000)
        self.send_response(200)
        self.send_header("Content-Type", "image/png")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def _respond_sync_fault(
        self, target: str, item_index: int | None, data: bytes, content_type: str
    ) -> bool:
        """Write one configured Sync failure, or return False for a normal response."""
        fault = self.fixture.consume_sync_fault(target, item_index)
        if fault is None:
            return False
        mode = fault["mode"]
        delay = fault["delayMs"]
        if delay:
            time.sleep(delay / 1_000)
        elif mode == "timeout":
            time.sleep(30)
        if mode == "slow":
            return False
        if mode in {"connection-reset", "timeout"}:
            try:
                self.connection.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            self.close_connection = True
            return True
        if mode == "flaky-500":
            self._json(500, {"status": "sync_fixture_failure"})
            return True
        if mode in {"rate-limit", "service-unavailable"}:
            status = 429 if mode == "rate-limit" else 503
            body = json.dumps({"status": mode}).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Retry-After", str(fault["retryAfter"]))
            self.end_headers()
            self.wfile.write(body)
            return True
        if mode == "captive-portal":
            body = b"<!doctype html><title>Network sign-in</title>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return True
        if mode == "corrupt-sha":
            body = bytes([data[0] ^ 0x01]) + data[1:] if data else b"x"
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return True
        if mode == "truncated-image":
            body = data[:max(1, len(data) // 2)]
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)
            self.wfile.flush()
            self.close_connection = True
            return True
        if mode == "manifest-corrupt":
            body = b'{"syncVersion":1'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return True
        return False

    def _path_image(self, difficulty: str, etag: str) -> None:
        """Serve one generated path PNG with a publication-aware ETag.

        Args:
            difficulty: Valid generated fixture path difficulty.
            etag: Stable ETag for the selected image URL.
        """
        unchanged = self.headers.get("If-None-Match") == etag
        data = b"" if unchanged else fixture_path_image(difficulty)
        self.send_response(304 if unchanged else 200)
        self.send_header("Content-Type", "image/png")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        if not self.fixture.unpinned and self.fixture.scenario != "paths-operational-no-pub-header":
            self.send_header("X-FST-Publication-Id", str(self.fixture.publication_id))
        self.send_header("ETag", etag)
        self.end_headers()
        if data:
            self.wfile.write(data)

    def _respond_after_path_hold(self, respond: Callable[[], None], form: str) -> None:
        """Answer a Paths read, keeping its connection alive while a hold lasts.

        Held, the finished response's status line and headers go out at once and its
        body one byte per keep-alive tick, keeping the last byte until the release, so
        the client sees a slow server, not an idle one it times out (#620).

        Args:
            respond: Writes the complete response to ``self.wfile``.
            form: The read's form, ``image`` (PNG) or ``data`` (JSON).
        """
        if not self.fixture.path_hold_active(form):
            self.fixture.wait_for_path_release(form)
            respond()
            return
        self._respond_during_hold(respond, lambda keepalive: self.fixture.wait_for_path_release(form, keepalive))

    def _respond_during_hold(
        self, respond: Callable[[], None], wait: Callable[[Callable[[], None]], bool | None],
    ) -> None:
        """Send headers and a byte per tick, keeping the last byte for release.

        A waiter that returns false expired, so the client gets an incomplete
        transfer rather than an empty success.
        """
        stream, buffer = self.wfile, io.BytesIO()
        self.wfile = buffer
        try:
            respond()
        finally:
            self.wfile = stream
        data = buffer.getvalue()
        sent = data.find(b"\r\n\r\n") + 4

        def keepalive() -> None:
            nonlocal sent
            if sent < len(data) - 1:
                stream.write(data[sent:sent + 1])
                stream.flush()
                sent += 1

        try:
            stream.write(data[:sent])
            stream.flush()
            if wait(keepalive) is False:
                print("Held fixture response expired before release", file=sys.stderr, flush=True)
                self.close_connection = True
                return
            stream.write(data[sent:])
            stream.flush()
        except (BrokenPipeError, ConnectionResetError):
            # The client gave up; it is no longer waiting.
            self.close_connection = True

    # region Public-only endpoint fixtures
    def _freeze(self, status: int, reason: str | None = None) -> None:
        """Write a bounded 503 with an optional public-read freeze reason."""
        payload = b'{"status":' + str(status).encode() + b'}'
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Retry-After", "30")
        if reason:
            self.send_header("X-FST-Public-Read-Freeze-Reason", reason)
        self.end_headers()
        self.wfile.write(payload)

    def _inject_fault(self, path: str) -> bool:
        """Apply the active scenario, returning whether it answered the request."""
        scenario = self.fixture.scenario
        if not path.startswith("/api/") or path == "/api/publication" or scenario is None:
            return False
        if scenario == "service-down-503":
            self._freeze(503)
            return True
        if scenario == "transient-commit-503-then-200":
            if self.fixture.consume_fault_read(path) == 1:
                self._freeze(503, "publication-commit")
                return True
            return False
        if scenario == "scrape-freeze-rivals" and (
            "/rivals/" in path or "/leaderboard-rivals/" in path
        ):
            self._freeze(503, "scrape")
            return True
        if scenario == "scrape-freeze-bands" and "/bands/" in path:
            self._freeze(503, "scrape")
            return True
        if scenario == "player-syncing-202" and (match := PLAYER.fullmatch(path)):
            account_id = match.group(1)
            self._json(202, {
                "accountId": account_id, "displayName": "Syncing Player",
                "status": "syncing", "notYetPublished": True,
                "totalScores": 0, "scores": [],
            })
            return True
        if scenario == "publication-rollover-staggered":
            if path == "/api/songs":
                time.sleep(0.15)
            elif path == "/api/shop":
                time.sleep(0.45)
            elif PLAYER.fullmatch(path):
                time.sleep(0.30)
        return False

    def do_GET(self) -> None:
        """Serve public reads and explicitly allowlisted local-only test controls.

        Returns:
            None; every known outcome produces a complete HTTP response.
        """
        parsed = urlsplit(self.path)
        path = parsed.path
        query = parse_qs(parsed.query, keep_blank_values=True)
        self.fixture.record_request(path, self.path)
        if self.headers.get("X-API-Key") is not None or any(
            name.lower().startswith("x-fst-selected-") for name in self.headers
        ):
            self._json(400, {"status": "forbidden_client_header"})
            return
        if path.startswith("/api/") and not path.startswith("/api/sync/artwork/"):
            if not self._check_optional_app_version(path, query):
                return
        if path == "/api/sync/ws":
            self._sync_websocket(query)
            return
        if path == "/api/songs":
            self.fixture.refresh_test_reads("songs")
        elif path == "/api/rankings/Solo_Guitar":
            self.fixture.refresh_test_reads("lead")
        elif path == "/api/rankings/bands/Band_Duets" and query.get("teamKey") == ["fixture-team-1"]:
            self.fixture.refresh_test_reads("bandDetail")
        if self._inject_fault(path):
            return
        if path == "/__fixture__/health":
            self._json(200, {
                "ready": True, "sourceHashes": self.fixture.source_hashes,
                "options": self.fixture.options,
            })
        elif path == "/__fixture__/sync-fault":
            try:
                state = (
                    self.fixture.sync_fault()
                    if not query else self.fixture.configure_sync_fault(query)
                )
            except ValueError:
                self._json(400, {"status": "invalid_sync_fault"})
            else:
                self._json(200, state)
        elif path == "/__fixture__/sync-ws":
            if query:
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                self._json(200, {"connections": self.fixture.sync_ws_connections()})
        elif path == "/__fixture__/sync-hint":
            if set(query) - {"changed"} or len(query.get("changed", ["songs"])) != 1:
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                changed = query.get("changed", ["songs"])[0].split(",")
                self._json(200, self.fixture.broadcast_sync_hint(changed))
        elif path == "/__fixture__/refresh-test-reads":
            if query:
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                self._json(200, self.fixture.refresh_test_reads())
        elif path == "/__fixture__/scenario":
            self._json(200, {"scenario": self.fixture.scenario})
        elif path == "/__fixture__/advance-publication":
            unchanged_values = query.get("unchanged", [])
            if set(query) - {"unchanged"} or len(unchanged_values) > 1:
                self._json(400, {"status": "invalid_fixture_query"})
            elif not self.fixture.rollover_on_command:
                self._json(404, {"status": "not_found"})
            elif unchanged_values and unchanged_values != ["1"]:
                self._json(400, {"status": "invalid_fixture_query"})
            elif self.fixture.advance_publication(unchanged=unchanged_values == ["1"]):
                self._json(200, {"publicationId": 8})
            else:
                self._json(409, {"status": "publication_already_advanced"})
        elif path == "/__fixture__/publication-join-reads":
            if query:
                self._json(400, {"status": "invalid_fixture_query"})
            elif not self.fixture.mismatched_shop_rollover:
                self._json(404, {"status": "not_found"})
            else:
                self._json(200, self.fixture.publication_join_reads())
        elif path == "/__fixture__/hold-paths":
            # Holds Paths reads so a UI test can inspect the switch spinner (issue #430);
            # `form=image|data` holds only that form's reads (issue #649).
            seconds = query.get("seconds", [])
            forms = query.get("form", [])
            if (set(query) - {"seconds", "form"} or len(seconds) > 1 or len(forms) > 1
                    or (forms and (not seconds or forms[0] not in ("image", "data")))):
                self._json(400, {"status": "invalid_fixture_query"})
            elif not seconds:
                self._json(200, self.fixture.path_hold_status())
            elif not seconds[0].isdigit() or int(seconds[0]) > PATH_HOLD_LIMIT_SECONDS:
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                self._json(200, self.fixture.hold_paths(int(seconds[0]), forms[0] if forms else None))
        elif path == "/__fixture__/notification-retry":
            phases = query.get("phase", [])
            if set(query) != {"phase"} or len(phases) != 1 or phases[0] not in {"hold", "fail", "recover"}:
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                self.fixture.set_notification_phase(phases[0])
                self._json(200, {"phase": phases[0]})
        elif path == "/__fixture__/hold-account-search":
            phases = query.get("phase", [])
            if query and (set(query) != {"phase"} or phases not in (["hold"], ["release"])):
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                held = phases == ["hold"] if phases else None
                self._json(200, self.fixture.account_search_hold(held))
        elif path == "/__fixture__/hold-shop":
            phases = query.get("phase", [])
            if set(query) != {"phase"} or phases not in (["hold"], ["release"]):
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                self.fixture.set_shop_held(phases == ["hold"])
                self._json(200, {"phase": phases[0]})
        elif path == "/__fixture__/hold-songs":
            phases = query.get("phase", [])
            if set(query) != {"phase"} or phases not in (["hold"], ["release"]):
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                self.fixture.set_songs_held(phases == ["hold"])
                self._json(200, {"phase": phases[0]})
        elif path in ("/__fixture__/hold-suggestions", "/__fixture__/hold-band-rankings"):
            phases = query.get("phase", [])
            if set(query) != {"phase"} or phases not in (["hold"], ["release"]):
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                ready = (self.fixture.suggestions_ready if path.endswith("suggestions")
                         else self.fixture.band_rankings_ready)
                ready.clear() if phases == ["hold"] else ready.set()
                self._json(200, {"phase": phases[0]})
        elif path == "/__fixture__/hold-band-index":
            phases = query.get("phase", [])
            if set(query) != {"phase"} or phases not in (["hold"], ["release"]):
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                self.fixture.set_empty_band_held(phases == ["hold"])
                self._json(200, {"phase": phases[0]})
        elif path == "/__fixture__/hold-full-rankings":
            phases = query.get("phase", [])
            targets = query.get("target", ["lead"])
            keys = {"lead": ("Solo_Guitar", 1, 25), "next": ("Solo_Guitar", 2, 25),
                    "drums": ("Solo_Drums", 1, 25), "overview": ("Solo_Guitar", 1, 10)}
            if (set(query) - {"phase", "target"} or phases not in (["hold"], ["release"])
                    or len(targets) != 1 or targets[0] not in keys):
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                ready = self.fixture.full_rankings_ready[keys[targets[0]]]
                if phases == ["hold"]:
                    ready.clear()
                else:
                    ready.set()
                self._json(200, {"phase": phases[0]})
        elif path == "/__fixture__/hold-song-rivals":
            phases = query.get("phase", [])
            targets = query.get("target", ["initial"])
            accounts = {"initial": "fixture-riv", "retry": "fixture-riv-503"}
            if (set(query) - {"phase", "target"} or phases not in (["hold"], ["release"])
                    or len(targets) != 1 or targets[0] not in accounts):
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                ready = self.fixture.song_rivals_ready[accounts[targets[0]]]
                if phases == ["hold"]:
                    ready.clear()
                else:
                    ready.set()
                self._json(200, {"phase": phases[0]})
        elif path == "/__fixture__/rivals-retry-reads":
            if query:
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                self._json(200, self.fixture.get_rivals_retry_reads())
        elif path == "/__fixture__/band-search-freeze":
            phases = query.get("phase", [])
            if set(query) != {"phase"} or phases not in (["freeze"], ["recover"]):
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                self.fixture.set_band_search_frozen(phases == ["freeze"])
                self._json(200, {"phase": phases[0]})
        elif path == "/__fixture__/last-score-query":
            self._json(200, {"last": self.fixture.last_score_query()})
        elif path == "/__fixture__/last-full-score-query":
            self._json(200, {"last": self.fixture.last_full_score_query()})
        elif path == "/__fixture__/syncing-profile-reads":
            self._json(200, {"reads": self.fixture.syncing_profile_reads()})
        elif path == "/__fixture__/shop-visible":
            if self.fixture.acknowledge_visible_shop():
                self._json(200, {"stopping": True})
                print("Shop fixture stopped after visual acknowledgement", flush=True)
                self.fixture.shutdown()
            else:
                self._json(409, {"status": "shop_not_ready"})
        elif path == "/__fixture__/requests":
            prefixes = query.get("prefix", [""])
            if set(query) - {"prefix"} or len(prefixes) != 1:
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                self._json(200, self.fixture.requests(prefixes[0]))
        elif path == "/api/sync":
            self._sync_manifest(query)
        elif match := re.fullmatch(r"/api/sync/artwork/([0-9a-f]+)", path):
            sha = match.group(1)
            if len(sha) != 64:
                self._json(400, {"status": "invalid_artwork_sha"})
            else:
                self._sync_artwork(sha)
        elif path.startswith("/api/sync/artwork/"):
            self._json(400, {"status": "invalid_artwork_sha"})
        elif path == "/api/publication":
            self._json(200, self.fixture.publication())
        elif path == "/__fixture__/shop-browser":
            data = b"<!doctype html><html lang=en><title>Fixture Item Shop</title><h1>Fixture Item Shop</h1></html>"
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        elif path == "/api/features":
            self._json(200, {"appManual": False, "feedback": True})
        elif path.startswith("/api/feedback/"):
            self._feedback_status(path.removeprefix("/api/feedback/"))
        elif path == "/api/service-info":
            self._json(200, SERVICE_INFO_DISCOVERY if self.fixture.service_info_discovery
                       else SERVICE_INFO_IDLE)
        elif path == "/api/version":
            self._json(200, {"version": "fixture"})
        elif path == "/api/account/search":
            terms = query.get("q", [])
            limits = query.get("limit", [])
            if (set(query) != {"q", "limit"} or len(terms) != 1
                    or len(limits) != 1 or not 2 <= len(terms[0].strip()) <= 200):
                self._json(400, {"status": "invalid_account_search"})
                return
            try:
                limit = int(limits[0])
            except ValueError:
                self._json(400, {"status": "invalid_account_search"})
                return
            if not 1 <= limit <= 10:
                self._json(400, {"status": "invalid_account_search"})
                return
            term = terms[0].strip().casefold()
            if term == "blocked":
                self._json(403, {"status": "account_search_denied"})
                return
            if term == "busy":
                self._json(503, {"status": "account_search_unavailable"})
                return
            if term == "rate":
                self._json(429, {"status": "account_search_rate_limited"})
                return
            if term == "slowpoke":
                # Holds the global-search spinner on screen for UI tests (issue #299).
                time.sleep(SLOW_ACCOUNT_SEARCH_SECONDS)
                self._json(200, {"results": []})
                return
            if term == "held player search":
                if self.fixture.account_search_hold()["held"]:
                    self._respond_during_hold(
                        lambda: self._json(200, {"results": []}), self.fixture.wait_for_account_search,
                    )
                else:
                    self._json(200, {"results": []})
                return
            if term == "ab":
                candidates = tuple(
                    {
                        "accountId": f"fixture-rival-scroll-{index}",
                        "displayName": (
                            f"AB Fixture Rival {index} with a long synthetic search name "
                            "for scrolling and large-text layout"
                        ),
                    }
                    for index in range(1, 11)
                )
            elif self.fixture.metadata_edge:
                candidates = (
                    {"accountId": _edge_profile["accountId"],
                     "displayName": _edge_profile["displayName"]},
                )
            else:
                candidates = (
                    {"accountId": "fixture-player-1", "displayName": "Fixture Player 1"},
                    {"accountId": "fixture-player-2", "displayName": "Fixture Player 2"},
                    {"accountId": "fixture-cpp", "displayName": "C++"},
                    {"accountId": "fixture-syncing", "displayName": "Syncing Player"},
                    {"accountId": "fixture-empty", "displayName": "Empty Player"},
                    {"accountId": "fixture-denied", "displayName": "Denied Player"},
                )
            matches = [
                player for player in candidates
                if (player["displayName"].casefold().startswith(term) if len(term) <= 2
                    else term in player["displayName"].casefold())
            ]
            if self.fixture.long_row_text:
                matches = _with_long_row_text(matches, titles=False)
            self._json(200, {"results": matches[:limit]})
        elif path == "/api/bands/search":
            self._band_search(query)
        elif match := PLAYER_HISTORY.fullmatch(path):
            account_id = match.group(1)
            if set(query) - {"songId", "instrument"}:
                self._json(400, {"status": "invalid_player_history_query"})
                return
            pin = self.headers.get("X-FST-Publication-Id")
            if pin is not None and pin != str(self.fixture.publication_id):
                self._json(409, {"status": "publication_changed"})
                return
            if account_id == "fixture-syncing":
                self._json(202, {
                    "accountId": account_id, "count": 0, "history": [],
                    "status": "syncing", "notYetPublished": True,
                })
            elif account_id == "fixture-player-1":
                self._json(200, {
                    "accountId": account_id, "count": 2, "history": [
                        {
                            "songId": "fixture-pulse", "instrument": "Solo_Guitar",
                            "oldScore": 700000, "newScore": 850000,
                            "oldRank": 9, "newRank": 4, "accuracy": 991200,
                            "isFullCombo": True, "stars": 5, "season": 40,
                            "scoreAchievedAt": "2024-01-05T00:00:00Z",
                            "changedAt": "2024-01-05T00:00:00Z",
                        },
                        {
                            "songId": "fixture-pulse", "instrument": "Solo_Guitar",
                            "oldScore": None, "newScore": 700000,
                            "oldRank": None, "newRank": 9, "accuracy": 954500,
                            "isFullCombo": False, "stars": 4, "season": 39,
                            "scoreAchievedAt": "2024-01-01T00:00:00Z",
                            "changedAt": "2024-01-01T00:00:00Z",
                        },
                    ],
                })
            elif account_id == "fixture-history-multi":
                # Score History instrument switching (issue #31): Lead pages (eight
                # rows), Bass fits one page (two rows), Drums has a gold full combo.
                self._json(200, _multi_instrument_history(account_id))
            elif account_id == "fixture-history-fail":
                # Score History's failed state and Retry (issue #198).
                self._json(500, {"status": "internal_error"})
            else:
                # Every other fixture account is "unregistered" (never tracked for
                # history): the real service 404s and `FestivalAPI.playerHistory`
                # translates that into `PlayerHistoryState.unregistered`.
                self._json(404, {"status": "unknown_history_player"})
        elif match := PLAYER_NOTIFICATIONS.fullmatch(path):
            account_id = match.group(1)
            limits = query.get("limit", ["50"])
            if set(query) - {"limit"} or len(limits) != 1:
                self._json(400, {"status": "invalid_notifications_query"})
                return
            try:
                limit = int(limits[0])
            except ValueError:
                self._json(400, {"status": "invalid_notifications_query"})
                return
            if not 1 <= limit <= 200:
                self._json(400, {"status": "invalid_notifications_query"})
                return
            pin = self.headers.get("X-FST-Publication-Id")
            if pin is not None and pin != str(self.fixture.publication_id):
                self._json(409, {"status": "publication_changed"})
                return
            if account_id == "fixture-notify-retry" and not self.fixture.notification_recovers():
                self._json(500, {"status": "internal_error"})
            elif account_id in {"fixture-notify-rankings", "fixture-notify-retry"}:
                self._json(200, {
                    "generatedAt": "2024-01-05T00:00:00Z", "expiresAfterHours": 72,
                    "notificationsGenerated": True, "items": [{
                        "eventId": 1, "notificationGuid": f"{account_id}-1",
                        "accountId": account_id, "instrument": "Solo_Guitar",
                        "eventKind": "player_total_score_rank_improved",
                        "oldRank": 15, "newRank": 3,
                        "detectedAt": "2024-01-05T00:00:00Z",
                        "expiresAt": "2024-02-05T00:00:00Z",
                    }],
                })
            elif account_id in {"fixture-player-1", "fixture-notify-aggregate", "fixture-notify-publication"}:
                if account_id == "fixture-notify-publication" and self.fixture.publication_id == 7:
                    limit = 1
                self._json(200, {
                    "generatedAt": "2024-01-05T00:00:00Z", "expiresAfterHours": 72,
                    "sourceRunId": 1, "sourceCompletedAt": "2024-01-05T00:00:00Z",
                    "notificationsGenerated": True, "items": [
                        {
                            "eventId": 1, "notificationGuid": "fixture-notif-1",
                            "accountId": account_id,
                            "eventKind": "player_song_rank_improved",
                            "songId": "fixture-pulse", "instrument": "Solo_Guitar",
                            "oldRank": 9, "newRank": 4,
                            "detectedAt": "2024-01-05T00:00:00Z",
                            "expiresAt": "2024-02-05T00:00:00Z",
                        },
                        {
                            "eventId": 2, "notificationGuid": "fixture-notif-2",
                            "accountId": account_id, "instrument": "Solo_Guitar",
                            "detectedAt": "2024-01-04T00:00:00Z",
                            "expiresAt": "2024-02-04T00:00:00Z",
                            **({
                                "eventKind": "player_total_score_improved", "oldNumeric": 1200, "newNumeric": 1500,
                            } if account_id == "fixture-notify-aggregate" else {
                                "eventKind": "player_fc_achieved", "songId": "fixture-pulse",
                            }),
                        },
                    ][:limit],
                })
            elif account_id in {"fixture-notify-multi", "fixture-notify-multi-followed"}:
                tail = [{
                    "eventId": 2, "notificationGuid": "fixture-notify-multi-tail",
                    "accountId": account_id, "songId": "fixture-pulse",
                    "eventKind": "player_fc_achieved", "instrument": "Solo_Guitar",
                    "detectedAt": "2024-01-04T00:00:00Z",
                    "expiresAt": "2024-02-04T00:00:00Z",
                }] if account_id == "fixture-notify-multi-followed" else []
                self._json(200, {
                    "generatedAt": "2024-01-05T00:00:00Z", "expiresAfterHours": 72,
                    "notificationsGenerated": True, "items": [{
                        "eventId": 1, "notificationGuid": "fixture-notify-multi-1",
                        "accountId": account_id, "songId": "fixture-pulse",
                        "eventKind": "player_first_score", "instrument": "Solo_Guitar",
                        "detectedAt": "2024-01-05T00:00:00Z",
                        "expiresAt": "2024-02-05T00:00:00Z",
                        "payload": {"coalescedEvents": [
                            {
                                "eventKind": "player_first_score", "instrument": instrument,
                                "newNumeric": score, "newRank": rank, "newFullCombo": True, "newStars": 6,
                            }
                            for instrument, score, rank in [
                                ("Solo_Guitar", 123450, 15), ("Solo_Bass", 104230, 21),
                                ("Solo_Drums", 141550, 12), ("Solo_Vocals", 76840, 8),
                            ]
                        ]},
                    }, *tail][:limit],
                })
            elif account_id == NOTIFY_VARIED_ACCOUNT:
                instruments = ["Solo_Guitar", "Solo_Bass", "Solo_Drums", "Solo_Vocals"]
                flags = [
                    "player_first_score",
                    "player_score_pb",
                    "player_stars_improved",
                    "player_gold_stars_achieved",
                    "player_fc_achieved",
                    "player_difficulty_bumped",
                ]
                items = []
                for index in range(NOTIFY_VARIED_COUNT):
                    item = {
                        "eventId": index + 1,
                        "notificationGuid": f"{NOTIFY_VARIED_ACCOUNT}-{index}",
                        "accountId": account_id,
                        "detectedAt": f"2024-01-05T{23 - index % 24:02d}:00:00Z",
                        "expiresAt": "2024-02-05T00:00:00Z",
                    }
                    if index % 6 == 0:
                        count = 1 + (index // 6) % 6
                        item.update({
                            "eventKind": "player_first_score",
                            "songId": "fixture-pulse",
                            "instrument": instruments[index % 4],
                            "payload": {
                                "coalescedEvents": [
                                    {
                                        "eventKind": flag,
                                        "instrument": instruments[index % 4],
                                        "newNumeric": 123_000 + sub_index * 17,
                                        "newRank": 20 + sub_index,
                                        "newStars": 5 if sub_index % 2 else 6,
                                        "newFullCombo": flag == "player_fc_achieved",
                                        "oldNumeric": 99_000 + sub_index * 17,
                                        "oldRank": 30 + sub_index,
                                        "oldStars": 4,
                                        "oldDifficulty": 3,
                                        "newDifficulty": 5,
                                    }
                                    for sub_index, flag in enumerate(flags[:count])
                                ],
                            },
                        })
                    elif index % 6 == 1:
                        item.update({
                            "eventKind": "player_first_score",
                            "songId": "fixture-pulse",
                            "instrument": "Solo_Guitar",
                            "payload": {
                                "coalescedEvents": [
                                    {
                                        "eventKind": flags[(index + sub_index) % len(flags)],
                                        "instrument": instrument,
                                        "newNumeric": 100_000 + index * 100 + sub_index,
                                        "newRank": 10 + sub_index,
                                        "newStars": 6,
                                        "newFullCombo": sub_index % 2 == 0,
                                    }
                                    for sub_index, instrument in enumerate(
                                        instruments[:2 + (index // 6) % 3]
                                    )
                                ],
                            },
                        })
                    elif index % 6 == 2:
                        item.update({
                            "eventKind": "player_total_score_improved",
                            "oldNumeric": 1_000 + index * 10,
                            "newNumeric": 1_300 + index * 10,
                        })
                    elif index % 6 == 3:
                        item.update({
                            "eventKind": "service_new_shop_song",
                            "songId": f"fixture-varied-song-{index}",
                            "payload": {
                                "songTitle": (
                                    "A Long Newly Available Song Title for Fast "
                                    f"Scroll Layout Verification {index}"
                                ),
                                "artist": "A Fixture Artist With a Deliberately Long Name",
                                "albumArt": f"fixture-varied-art-{index}",
                            },
                        })
                    elif index % 6 == 4:
                        item.update({
                            "eventKind": "player_fc_achieved",
                            "songId": "fixture-pulse",
                            "instrument": instruments[index % len(instruments)],
                            "newStars": 6,
                        })
                    else:
                        item.update({
                            "eventKind": "player_song_rank_improved",
                            "songId": "fixture-pulse",
                            "instrument": instruments[index % len(instruments)],
                            "oldRank": 500 + index,
                            "newRank": index + 1,
                        })
                    items.append(item)
                self._json(200, {
                    "generatedAt": "2024-01-05T00:00:00Z", "expiresAfterHours": 72,
                    "sourceRunId": 1, "sourceCompletedAt": "2024-01-05T00:00:00Z",
                    "notificationsGenerated": True, "items": items[:limit],
                })
            elif account_id == NOTIFY_MANY_ACCOUNT:
                # A feed long enough to scroll under the sheet's pinned "New" title
                # (#469, the accessibility journey for #322's row separators).
                instruments = ["Solo_Guitar", "Solo_Bass", "Solo_Drums", "Solo_Vocals"]
                self._json(200, {
                    "generatedAt": "2024-01-05T00:00:00Z", "expiresAfterHours": 72,
                    "sourceRunId": 1, "sourceCompletedAt": "2024-01-05T00:00:00Z",
                    "notificationsGenerated": True, "items": [
                        {
                            "eventId": index + 1,
                            "notificationGuid": f"{NOTIFY_MANY_ACCOUNT}-{index}",
                            "accountId": account_id,
                            "eventKind": "player_song_rank_improved",
                            "songId": "fixture-pulse", "instrument": instruments[index % 4],
                            "oldRank": 500 + index, "newRank": index + 1,
                            "detectedAt": f"2024-01-05T{23 - index % 24:02d}:00:00Z",
                            "expiresAt": "2024-02-05T00:00:00Z",
                        }
                        for index in range(NOTIFY_MANY_COUNT)
                    ][:limit],
                })
            else:
                # Both empty variants are envelopes, never a 404.
                generated = account_id == "fixture-notify-empty-generated"
                self._json(200, {
                    "generatedAt": "2024-01-05T00:00:00Z", "expiresAfterHours": 72,
                    "sourceRunId": 1 if generated else None,
                    "sourceCompletedAt": "2024-01-05T00:00:00Z" if generated else None,
                    "notificationsGenerated": generated, "items": [],
                })
        elif match := BAND_RANKINGS.fullmatch(path):
            band_type = match.group(1)
            if band_type not in BAND_TYPES:
                self._json(404, {"status": "unknown_band_type"})
                return
            pin = self.headers.get("X-FST-Publication-Id")
            if pin is not None and pin != str(self.fixture.publication_id):
                self._json(409, {"status": "publication_changed"})
                return
            rank_by = query.get("rankBy", ["totalscore"])[0]
            try:
                page = int(query.get("page", ["1"])[0])
                page_size = int(query.get("pageSize", ["10"])[0])
            except ValueError:
                self._json(400, {"status": "invalid_pagination"})
                return
            if page < 1 or not 1 <= page_size <= 200:
                self._json(400, {"status": "invalid_pagination"})
                return
            team_keys = query.get("teamKey", [])
            if not team_keys and page_size == 25 and not self.fixture.band_rankings_ready.wait(timeout=25):
                self._json(504, {"status": "fixture_band_rankings_hold_expired"})
                return
            if team_keys:
                team_key = team_keys[0]
                if team_key == "fixture-team-503":
                    self.send_response(503)
                    self.send_header("Retry-After", "30")
                    self.send_header("X-Fst-Public-Read-Freeze-Reason", "scrape")
                    self.send_header("Cache-Control", "no-store")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                known = {
                    "fixture-team-1": 1, "fixture-team-2": 2,
                }
                deep = re.fullmatch(r"fixture-team-(\d+)", team_key)
                if self.fixture.large_rankings and deep and 2 < int(deep.group(1)) <= LARGE_RANKINGS_TEAMS:
                    known[team_key] = int(deep.group(1))
                selected = (
                    _band_detail(team_key, known[team_key], band_type)
                    if team_key in known else None
                )
                self._json(200, {
                    "bandType": band_type, "rankBy": rank_by, "page": 1,
                    "pageSize": 1, "totalTeams": 2, "entries": [],
                    "selectedBandEntry": selected,
                })
                return
            total = LARGE_RANKINGS_TEAMS if self.fixture.large_rankings else 2
            start = (page - 1) * page_size
            entries = [
                _band_ranking_entry(rank)
                for rank in range(start + 1, min(start + page_size, total) + 1)
            ]
            if self.fixture.long_row_text:
                entries = _with_long_row_text(entries, titles=False)
            self._json(200, {
                "bandType": band_type, "rankBy": rank_by, "page": page,
                "pageSize": page_size, "totalTeams": total, "entries": entries,
            })
        elif match := PLAYER_RANK_HISTORY.fullmatch(path):
            # Pure-read `GET /api/rankings/{instrument}/{accountId}/history`
            # (`InstrumentDatabase.GetRankHistory`). The two player-demo accounts get
            # the committed 7-day series on every instrument; any other fixture
            # account is simply unranked (an empty `history`, never a 404).
            instrument, account_id = match.group(1), match.group(2)
            if instrument not in INSTRUMENTS:
                self._json(404, {"error": f"Unknown instrument: {instrument}"})
                return
            if set(query) - {"days", "leeway"}:
                self._json(400, {"status": "invalid_rank_history_query"})
                return
            ranked = account_id in {"fixture-player-1", "fixture-player-2"}
            self._json(200, {
                "instrument": instrument, "accountId": account_id,
                "history": PLAYER_RANK_HISTORY_DEMO["history"] if ranked else [],
            })
        elif match := BAND_HISTORY.fullmatch(path):
            band_type, team_key = match.group(1), match.group(2)
            if band_type not in BAND_TYPES:
                self._json(404, {"status": "unknown_band_type"})
                return
            try:
                days = int(query.get("days", ["30"])[0])
            except ValueError:
                self._json(400, {"status": "invalid_band_history_query"})
                return
            if not 1 <= days <= 3650:
                self._json(400, {"status": "invalid_band_history_query"})
                return
            if team_key == "fixture-team-1":
                history = [
                    {
                        "snapshotDate": date, "snapshotTakenAt": f"{date}T00:00:00Z",
                        "adjustedSkillRank": rank, "weightedRank": rank,
                        "fcRateRank": rank, "totalScoreRank": rank,
                        "adjustedSkillRating": 0.04 - rank * 0.01,
                        "weightedRating": 0.05 - rank * 0.01, "fcRate": 0.3,
                        "totalScore": 49_500_000, "songsPlayed": 29,
                        "totalChartedSongs": 50, "totalRankedTeams": 2,
                    }
                    for rank, date in enumerate(
                        ["2024-01-01", "2024-01-02", "2024-01-03"], start=1
                    )
                ]
            else:
                history = []
            self._json(200, {
                "bandType": band_type, "teamKey": team_key, "days": days,
                "history": history, "historyStatus": None, "historyMessage": None,
            })
        elif match := BAND_SONG_ROWS.fullmatch(path):
            # Songs' band score index (#340): real selections use colon-separated member IDs.
            band_type, team_key = match.group(1), match.group(2)
            if band_type not in BAND_TYPES:
                self._json(404, {"status": "unknown_band_type"})
                return
            if team_key in ("fixture-team-unavailable", "fixture-player-1:fixture-band-unavailable"):
                self._json(503, {"title": "Published band song data unavailable"})
                return
            if (band_type == "Band_Duets" and team_key == "fixture-player-1:fixture-band-empty"
                    and not self.fixture.wait_for_empty_band()):
                self._json(503, {"status": "fixture_band_index_not_released"})
                return
            combo = query.get("combo", [None])[0]
            entries = [{
                "songId": "fixture-pulse", "comboId": combo, "rank": 1,
                "totalEntries": 10, "percentile": 0.1, "score": 1_234_567,
                "accuracy": 970_000, "isFullCombo": True, "stars": 6,
                "season": 10, "endTime": "2026-09-27T00:00:00Z",
            }] if team_key in ("fixture-team-1", "fixture-player-1:fixture-player-2") else []
            self._json(200, {
                "bandType": band_type, "teamKey": team_key, "comboId": combo,
                "count": len(entries), "entries": entries,
            })
        elif match := BAND_SONGS.fullmatch(path):
            band_type, team_key = match.group(1), match.group(2)
            if band_type not in BAND_TYPES:
                self._json(404, {"status": "unknown_band_type"})
                return
            try:
                limit = int(query.get("limit", ["5"])[0])
            except ValueError:
                self._json(400, {"status": "invalid_band_songs_query"})
                return
            if not 1 <= limit <= 20:
                self._json(400, {"status": "invalid_band_songs_query"})
                return
            if team_key == "fixture-team-1":
                best = [{
                    "songId": "fixture-pulse", "comboId": None, "rank": 1,
                    "totalEntries": 10, "percentile": 0.1, "score": 95_000,
                    "accuracy": 970_000, "isFullCombo": True, "stars": 5,
                    "season": 10, "endTime": None,
                }]
                worst = [{
                    "songId": "fixture-ghost-song", "comboId": None, "rank": 8,
                    "totalEntries": 10, "percentile": 0.8, "score": 40_000,
                    "accuracy": 800_000, "isFullCombo": False, "stars": 2,
                    "season": 10, "endTime": None,
                }]
            else:
                best, worst = [], []
            self._json(200, {
                "bandType": band_type, "teamKey": team_key, "limit": limit,
                "best": best[:limit], "worst": worst[:limit],
            })
        elif COMBO_RANKINGS.fullmatch(path) or PLAYER_COMBO_RANKING.fullmatch(path):
            # Pure-read `GET /api/rankings/combo[/{accountId}]?combo=&rankBy=` (issue #602): 400 for fewer
            # than two instruments, 404 for cross-group combos, like the service; the fixture roster ranks
            # the same three players (padded by `--large-rankings`).
            combo = query.get("combo", [""])[0].lower()
            if (status := _combo_id_status(combo)) is not None:
                self._json(status, {"status": "invalid_combo" if status == 400 else "unsupported_combo"})
                return
            rank_by = query.get("rankBy", ["totalscore"])[0]
            roster = [
                ("fixture-player-1", "Fixture Player 1"),
                ("fixture-player-2", "Fixture Player 2"),
                ("fixture-rank-3", "Fixture Rank 3"),
            ]
            if self.fixture.large_rankings:
                roster += [
                    (f"fixture-rank-{n}", f"Fixture Rank {n}")
                    for n in range(len(roster) + 1, LARGE_RANKINGS_ACCOUNTS + 1)
                ]
            total = len(roster)
            if match := PLAYER_COMBO_RANKING.fullmatch(path):
                account_id = match.group(1)
                if account_id == "fixture-rank-fail":
                    self._json(500, {"status": "internal_error"})
                    return
                if account_id == OUTSIDE_VIEWER_ACCOUNT:
                    self._json(200, {
                        **_combo_ranking_entry(OUTSIDE_VIEWER_RANK, account_id, OUTSIDE_VIEWER_NAME),
                        "comboId": combo, "rankBy": rank_by, "totalAccounts": max(total, OUTSIDE_VIEWER_TOTAL),
                    })
                    return
                ranks = {account: rank for rank, (account, _) in enumerate(roster, start=1)}
                if account_id not in ranks:
                    self._json(404, {"status": "account_not_ranked"})
                    return
                rank = ranks[account_id]
                self._json(200, {
                    **_combo_ranking_entry(rank, account_id, roster[rank - 1][1]),
                    "comboId": combo, "rankBy": rank_by, "totalAccounts": total,
                })
                return
            pin = self.headers.get("X-FST-Publication-Id")
            if pin is not None and pin != str(self.fixture.publication_id):
                self._json(409, {"status": "publication_changed"})
                return
            try:
                page = int(query.get("page", ["1"])[0])
                page_size = int(query.get("pageSize", ["10"])[0])
            except ValueError:
                self._json(400, {"status": "invalid_pagination"})
                return
            if page < 1 or not 1 <= page_size <= 200:
                self._json(400, {"status": "invalid_pagination"})
                return
            start = (page - 1) * page_size
            entries = [
                _combo_ranking_entry(rank, account_id, display_name)
                for rank, (account_id, display_name) in enumerate(roster[start:start + page_size], start=start + 1)
            ]
            if self.fixture.long_row_text:
                entries = _with_long_row_text(entries, titles=False)
            self._json(200, {
                "comboId": combo, "rankBy": rank_by, "page": page, "pageSize": page_size, "totalAccounts": total,
                "entries": entries,
            })
        elif match := PLAYER_INSTRUMENT_RANKING.fullmatch(path):
            instrument, account_id = match.group(1), match.group(2)
            if instrument not in INSTRUMENTS:
                self._json(404, {"status": "unknown_instrument"})
                return
            if account_id == "fixture-rank-fail":
                self._json(500, {"status": "internal_error"})
                return
            roster = {
                "fixture-player-1": (1, "Fixture Player 1"),
                "fixture-player-2": (2, "Fixture Player 2"),
                "fixture-rank-3": (3, "Fixture Rank 3"),
            }
            total = LARGE_RANKINGS_ACCOUNTS if self.fixture.large_rankings else len(roster)
            deep = re.fullmatch(r"fixture-rank-(\d+)", account_id)
            if self.fixture.large_rankings and deep and 3 < int(deep.group(1)) <= total:
                roster[account_id] = (int(deep.group(1)), f"Fixture Rank {deep.group(1)}")
            if account_id == OUTSIDE_VIEWER_ACCOUNT:
                roster[account_id] = (OUTSIDE_VIEWER_RANK, OUTSIDE_VIEWER_NAME)
                total = max(total, OUTSIDE_VIEWER_TOTAL)
            if account_id not in roster:
                self._json(404, {"status": "account_not_ranked"})
                return
            rank, display_name = roster[account_id]
            entry = _ranking_entry(rank, account_id, display_name)
            if account_id == OUTSIDE_VIEWER_ACCOUNT:
                entry["songsPlayed"] = 30  # The rank-seeded count would go negative this deep.
            self._json(200, {
                **entry,
                "instrument": instrument, "totalRankedAccounts": total,
            })
        elif match := RANKINGS.fullmatch(path):
            instrument = match.group(1)
            if instrument not in INSTRUMENTS:
                self._json(404, {"status": "unknown_instrument"})
                return
            pin = self.headers.get("X-FST-Publication-Id")
            if pin is not None and pin != str(self.fixture.publication_id):
                self._json(409, {"status": "publication_changed"})
                return
            rank_by = query.get("rankBy", ["totalscore"])[0]
            try:
                page = int(query.get("page", ["1"])[0])
                page_size = int(query.get("pageSize", ["10"])[0])
            except ValueError:
                self._json(400, {"status": "invalid_pagination"})
                return
            if page < 1 or not 1 <= page_size <= 200:
                self._json(400, {"status": "invalid_pagination"})
                return
            ready = self.fixture.full_rankings_ready.get((instrument, page, page_size))
            if ready is not None and not ready.wait(timeout=25):
                self._json(504, {"status": "fixture_full_rankings_hold_expired"})
                return
            roster = [
                ("fixture-player-1", "Fixture Player 1"),
                ("fixture-player-2", "Fixture Player 2"),
                ("fixture-rank-3", "Fixture Rank 3"),
            ]
            if self.fixture.large_rankings:
                roster += [
                    (f"fixture-rank-{n}", f"Fixture Rank {n}")
                    for n in range(len(roster) + 1, LARGE_RANKINGS_ACCOUNTS + 1)
                ]
            total = len(roster)
            start = (page - 1) * page_size
            entries = [
                _ranking_entry(rank, account_id, display_name)
                for rank, (account_id, display_name)
                in enumerate(roster[start:start + page_size], start=start + 1)
            ]
            if self.fixture.long_row_text:
                entries = _with_long_row_text(entries, titles=False)
            self._json(200, {
                "instrument": instrument, "rankBy": rank_by, "page": page,
                "pageSize": page_size, "totalAccounts": total, "entries": entries,
            })
        elif match := PLAYER_BANDS.fullmatch(path):
            account_id = match.group(1)
            groups = query.get("group", ["all"])
            if set(query) - {"group", "page", "pageSize"} or len(groups) != 1:
                self._json(400, {"status": "invalid_player_bands_query"})
                return
            group = groups[0]
            if group not in ("all", "duos", "trios", "quads"):
                self._json(400, {"status": "invalid_player_bands_query"})
                return
            try:
                page = int(query.get("page", ["1"])[0])
                page_size = int(query.get("pageSize", ["25"])[0])
            except ValueError:
                self._json(400, {"status": "invalid_pagination"})
                return
            if page < 1 or not 1 <= page_size <= 100:
                self._json(400, {"status": "invalid_pagination"})
                return
            if account_id == "fixture-player-1":
                by_group = {
                    "duos": [
                        _player_band_entry(
                            "fixture-band-1" if index == 1 else f"fixture-pband-duo-{index}",
                            "fixture-team-1" if index == 1 else f"fixture-pteam-duo-{index}",
                            "Band_Duets", 2
                        )
                        for index in range(1, 19)
                    ],
                    "trios": [
                        _player_band_entry(
                            f"fixture-pband-trio-{index}", f"fixture-pteam-trio-{index}",
                            "Band_Trios", 3
                        )
                        for index in range(1, 9)
                    ],
                    "quads": [
                        _player_band_entry(
                            f"fixture-pband-quad-{index}", f"fixture-pteam-quad-{index}",
                            "Band_Quad", 4
                        )
                        for index in range(1, 5)
                    ],
                }
                by_group["all"] = by_group["duos"] + by_group["trios"] + by_group["quads"]
                entries = by_group[group]
            else:
                entries = []
            total = len(entries)
            start = (page - 1) * page_size
            self._json(200, {
                "accountId": account_id, "totalCount": total,
                "entries": entries[start:start + page_size],
            })
        elif match := PLAYER.fullmatch(path):
            account_id = match.group(1)
            if query:
                self._json(400, {"status": "invalid_player_query"})
                return
            pin = self.headers.get("X-FST-Publication-Id")
            if pin is not None and pin != str(self.fixture.publication_id):
                self._json(409, {"status": "publication_changed"})
                return
            if self.fixture.metadata_edge:
                if account_id == _edge_profile["accountId"]:
                    self._json(200, _edge_profile)
                else:
                    self._json(404, {"status": "unknown_metadata_edge_player"})
            elif account_id == "fixture-denied":
                self._json(403, {"status": "player_profile_denied"})
            elif account_id == "fixture-syncing":
                self.fixture.record_syncing_profile_read()
                self._json(202, {
                    "accountId": account_id, "displayName": "Syncing Player",
                    "status": "syncing", "notYetPublished": True,
                    "totalScores": 0, "scores": [],
                })
            elif account_id in ("fixture-song-filters", "fixture-song-top-one"):
                top_one = account_id == "fixture-song-top-one"
                self._json(200, {
                    "accountId": account_id,
                    "displayName": "Fixture Song Top One" if top_one else "Fixture Song Filters",
                    "totalScores": 3, "scores": [
                        {"si": "fixture-pulse", "ins": "01", "sc": 99_900, "acc": 1000,
                         "fc": True, "st": 6, "sn": 9, "pct": 0.008 if top_one else 0.04,
                         "rk": 1, "te": 125 if top_one else 25},
                        {"si": "fixture-orbit", "ins": "01", "sc": 80_000, "acc": 900,
                         "fc": False, "sn": 8, "pct": 0.5, "rk": 13, "te": 26},
                        {"si": "fixture-orbit", "ins": "10", "sc": 90_000, "acc": 950,
                         "fc": False, "st": 5, "sn": 8, "pct": 0.2, "rk": 2, "te": 10},
                    ],
                })
            elif account_id == "fixture-leeway":
                self._json(200, {
                    "accountId": account_id, "displayName": "Fixture Leeway",
                    "totalScores": 1, "scores": [{
                        "si": "fixture-pulse", "ins": "01", "sc": 104_000,
                        "acc": 990, "fc": False, "st": 5, "rk": 1, "te": 26, "ml": 4,
                        "vs": [{"sc": 94_000, "acc": 970, "fc": True, "ml": -6,
                                "rt": [{"l": -6, "r": 7}]}],
                    }],
                })
            elif account_id == "fixture-rank-unranked":
                # A registered player with one Lead score but outside the
                # rankings roster, so `PLAYER_INSTRUMENT_RANKING` 404s and
                # `InstrumentGlobalRankView` shows its honest unranked state.
                self._json(200, {
                    "accountId": account_id, "displayName": "Fixture Rank Unranked",
                    "totalScores": 1, "scores": [{
                        "si": "fixture-pulse", "ins": "01", "sc": 80_000, "acc": 900,
                        "fc": False, "st": 3, "sn": 9, "pct": 0.5, "rk": 6, "te": 26,
                    }],
                })
            elif account_id == "fixture-rank-fail":
                # A registered player with one Lead score, so its Global Rank
                # section renders and calls `PLAYER_INSTRUMENT_RANKING`, which
                # this fixture always 500s for this one account (see above) —
                # exercises `InstrumentGlobalRankView`'s failed/retry state.
                self._json(200, {
                    "accountId": account_id, "displayName": "Fixture Rank Fail",
                    "totalScores": 1, "scores": [{
                        "si": "fixture-pulse", "ins": "01", "sc": 90_000, "acc": 950,
                        "fc": False, "st": 4, "sn": 9, "pct": 0.5, "rk": 5, "te": 26,
                    }],
                })
            elif account_id in ("fixture-empty", "fixture-cpp"):
                self._json(200, {
                    "accountId": account_id,
                    "displayName": "Empty Player" if account_id == "fixture-empty" else "C++",
                    "totalScores": 0, "scores": [],
                })
            elif account_id == "fixture-stat-width":
                self._json(200, {
                    "accountId": account_id, "displayName": "Fixture Stat Width",
                    "totalScores": 2592,
                    "scores": [
                        {"si": f"fixture-stat-{i}", "ins": "01", "sc": 90_000, "acc": 950,
                         "fc": i < 2468, "st": 5}
                        for i in range(2592)
                    ],
                })
            elif account_id == DENSE_SUGGESTIONS_ACCOUNT:
                self._json(200, dense_suggestions_profile())
            elif self.fixture.song_leaderboard_jump and account_id == SONG_LEADERBOARD_JUMP_ACCOUNT:
                self._json(200, {
                    "accountId": account_id, "displayName": SONG_LEADERBOARD_JUMP_NAME,
                    "totalScores": 1, "scores": [{
                        "si": "fixture-pulse", "ins": "01", "sc": SONG_LEADERBOARD_JUMP_SCORE,
                        "acc": 980, "fc": True, "st": 5, "sn": SONG_LEADERBOARD_JUMP_SEASON,
                        "rk": SONG_LEADERBOARD_JUMP_RANK, "te": SONG_LEADERBOARD_PAGING_ENTRIES,
                    }],
                })
            elif account_id in PLAYER_DEMO["profiles"]:
                profile = PLAYER_DEMO["profiles"][account_id]
                if (self.fixture.mismatched_shop_rollover
                        and self.fixture.publication_id == 8
                        and account_id == "fixture-player-2"):
                    profile = {
                        **profile,
                        "scores": [
                            {**score, "sc": ROLLOVER_PLAYER_2_LEAD_SCORE}
                            if score.get("si") == "fixture-pulse"
                            and score.get("ins") == "01" else score
                            for score in profile["scores"]
                        ],
                    }
                self._json(200, profile)
                if self.fixture.mismatched_shop_rollover:
                    self.fixture.record_publication_join_read("player")
            else:
                self._json(200, {
                    "accountId": account_id, "displayName": None,
                    "totalScores": 0, "scores": [],
                })
        elif path == "/api/shop":
            scenarios = query.get("scenario", ["demo"])
            if len(scenarios) != 1 or scenarios[0] not in (
                "demo", "empty", "error", "shop-empty", "shop-error",
                "shop-single", "art-error", "art-skip", "art-white", "art-rail"
            ):
                self._json(400, {"status": "unknown_fixture_scenario"})
                return
            if self.fixture.mismatched_shop_rollover and scenarios[0] != "demo":
                self._json(400, {"status": "unsupported_publication_join_scenario"})
                return
            if not self.fixture.wait_for_shop():
                self._json(504, {"status": "fixture_shop_hold_expired"})
                return
            if scenarios[0] in ("error", "shop-error"):
                self._json(503, {"status": "fixture_shop_unavailable"})
                return
            if self.fixture.metadata_edge:
                if scenarios[0] != "demo":
                    self._json(400, {"status": "unsupported_metadata_edge_scenario"})
                    return
                shop, etag = METADATA_EDGE["shop"], '"fst-fixture-metadata-edge-shop-v1"'
            elif scenarios[0] in ("empty", "shop-empty"):
                shop, etag = {
                    "count": 0, "songs": [], "newSongs": [], "lastUpdated": None,
                }, '"fst-fixture-shop-empty-v1"'
            elif scenarios[0] == "shop-single":
                shop, etag = {
                    **SHOP_DEMO,
                    "count": 1,
                    "songs": [SHOP_DEMO["songs"][0]],
                }, '"fst-fixture-shop-single-v1"'
            elif self.fixture.mismatched_shop_rollover and self.fixture.publication_id == 8:
                shop, etag = {
                    **SHOP_DEMO,
                    "count": 1,
                    "songs": [SHOP_DEMO["songs"][0]],
                }, '"fst-fixture-shop-rollover-v8"'
            elif scenarios[0] == "art-white":
                shop, etag = {
                    **SHOP_DEMO,
                    "songs": [
                        {**SHOP_DEMO["songs"][0], "albumArt": "/__fixture__/art/white.png"},
                        SHOP_DEMO["songs"][1],
                    ],
                }, '"fst-fixture-shop-white-v1"'
            elif self.fixture.shop_dense and scenarios[0] == "demo":
                shop, etag = {
                    **SHOP_DEMO,
                    "count": 3,
                    "songs": [*SHOP_DEMO["songs"], {
                        **SHOP_DEMO["songs"][0],
                        "songId": "fixture-cadence",
                        "title": "Fixture Cadence",
                        "shopUrl": "https://www.fortnite.com/item-shop/jam-tracks/fixture-cadence",
                        "isNew": False,
                    }],
                }, '"fst-fixture-shop-dense-v1"'
            else:
                shop, etag = SHOP_DEMO, SHOP_ETAG
            pin = self.headers.get("X-FST-Publication-Id")
            if pin is not None and pin != str(self.fixture.publication_id):
                self._json(409, {"status": "publication_changed"})
            elif self.headers.get("If-None-Match") == etag:
                self._json(304, None, etag=etag)
            else:
                self._json(200, shop, etag=etag)
                self.fixture.record_shop_read()
        elif path in (
            "/__fixture__/art/pulse.png", "/__fixture__/art/orbit.png",
            "/__fixture__/art/white.png", "/__fixture__/art/ice.png",
        ):
            delay_values = query.get("delayMs", [])
            if (set(query) - {"delayMs"}
                    or len(delay_values) > 1
                    or (delay_values and (
                        not delay_values[0].isdigit()
                        or not self.fixture.dense_suggestions
                        or not 0 <= int(delay_values[0]) <= 200
                    ))):
                self._json(400, {"status": "invalid_fixture_art_delay"})
                return
            self._art(
                path.split("/")[-1].removesuffix(".png"),
                int(delay_values[0]) if delay_values else 0,
            )
        elif match := re.fullmatch(r"/__fixture__/art/suggestion-(\d+)\.png", path):
            suggestions_index = int(match.group(1))
            delay_values = query.get("delayMs", [])
            if (
                not self.fixture.dense_suggestions
                or not self.fixture.distinct_suggestions_art
                or not 1 <= suggestions_index <= DENSE_SUGGESTIONS_SONG_COUNT
                or set(query) - {"delayMs"}
                or len(delay_values) > 1
                or (delay_values and (
                    not delay_values[0].isdigit()
                    or not 0 <= int(delay_values[0]) <= 200
                ))
            ):
                self._json(400, {"status": "invalid_distinct_suggestions_art"})
                return
            self._art(
                "",
                int(delay_values[0]) if delay_values else 0,
                suggestions_index=suggestions_index,
            )
        elif path == "/api/songs":
            scenarios = query.get("scenario", ["demo"])
            if len(scenarios) != 1 or scenarios[0] not in (
                "demo", "empty", "error", "shop-empty", "shop-error",
                "shop-single", "art-error", "art-skip", "art-white", "art-rail"
            ):
                self._json(400, {"status": "unknown_fixture_scenario"})
                return
            if self.fixture.mismatched_shop_rollover and scenarios[0] != "demo":
                self._json(400, {"status": "unsupported_publication_join_scenario"})
                return
            if not self.fixture.wait_for_songs():
                self._json(504, {"status": "fixture_songs_hold_expired"})
                return
            if self.fixture.mismatched_shop_rollover and self.fixture.publication_id == 8:
                pin = self.headers.get("X-FST-Publication-Id")
                if pin is not None and pin != "8":
                    self._json(409, {"status": "publication_changed"})
                else:
                    self.fixture.record_publication_join_read("failedSongs")
                    self._json(503, {"status": "fixture_new_songs_unavailable"})
                return
            if scenarios[0] == "error":
                self._json(503, {"status": "fixture_unavailable"})
                return
            if scenarios[0] == "art-white" and self.fixture.should_fail_white_catalogue():
                self._json(503, {"status": "fixture_initial_white_failure"})
                return
            if self.fixture.metadata_edge:
                if scenarios[0] != "demo":
                    self._json(400, {"status": "unsupported_metadata_edge_scenario"})
                    return
                songs, etag = METADATA_EDGE["songs"], '"fst-fixture-metadata-edge-songs-v1"'
            elif scenarios[0] == "empty":
                songs, etag = EMPTY_SONGS, EMPTY_ETAG
            elif scenarios[0] == "art-error":
                songs = {
                    **DEMO_SONGS,
                    "songs": [
                        {**song, "albumArt": f"/__fixture__/art/unavailable-{index}.png"}
                        for index, song in enumerate(DEMO_SONGS["songs"])
                    ],
                }
                etag = '"fst-fixture-art-error-v1"'
            elif scenarios[0] == "art-skip":
                missing = {
                    **DEMO_SONGS["songs"][0],
                    "songId": "fixture-missing",
                    "title": "Fixture Missing",
                    "albumArt": "/__fixture__/art/unavailable-middle.png",
                }
                songs = {
                    **DEMO_SONGS,
                    "count": 3,
                    "songs": [
                        DEMO_SONGS["songs"][0], missing, DEMO_SONGS["songs"][1],
                    ],
                }
                etag = '"fst-fixture-art-skip-v1"'
            elif scenarios[0] == "art-rail":
                songs = {
                    **DEMO_SONGS,
                    "songs": [
                        {**song, "albumArt": f"/__fixture__/art/{art}.png"}
                        for song, art in zip(DEMO_SONGS["songs"], ("white", "ice"))
                    ],
                }
                etag = '"fst-fixture-art-rail-v1"'
            elif scenarios[0] == "art-white":
                songs = {
                    **DEMO_SONGS,
                    "count": 1,
                    "songs": [{
                        **DEMO_SONGS["songs"][0],
                        "songId": "fixture-white",
                        "title": "Fixture White",
                        "albumArt": "/__fixture__/art/white.png",
                    }],
                }
                etag = '"fst-fixture-art-white-v1"'
            elif self.fixture.large_catalogue:
                catalogue = (
                    _dense_suggestions_songs(self.fixture.distinct_suggestions_art)
                    if self.fixture.dense_suggestions else LARGE_CATALOGUE_SONGS
                )
                rows = DEMO_SONGS["songs"] + catalogue
                songs = {**DEMO_SONGS, "count": len(rows), "songs": rows}
                etag = (
                    (
                        '"fst-fixture-dense-suggestions-distinct-art-v1"'
                        if self.fixture.distinct_suggestions_art
                        else '"fst-fixture-dense-suggestions-v1"'
                    )
                    if self.fixture.dense_suggestions
                    else '"fst-fixture-large-catalogue-v1"'
                )
            elif self.fixture.long_titles or self.fixture.long_row_text:
                rows = [
                    {**song, "title": LONG_TITLE} if song["songId"] == "fixture-pulse" else song
                    for song in DEMO_SONGS["songs"]
                ]
                songs = {**DEMO_SONGS, "songs": rows}
                etag = '"fst-fixture-long-titles-v1"'
            elif (
                self.fixture.rollover_on_command
                and not self.fixture.mismatched_shop_rollover
                and self.fixture.publication_id == 8
                and not self.fixture.rollover_unchanged
                and scenarios[0] == "demo"
            ):
                songs = {
                    **DEMO_SONGS,
                    "songs": [
                        {**song, "title": "Fixture Orbit (v8)"}
                        if song["songId"] == "fixture-orbit" else song
                        for song in DEMO_SONGS["songs"]
                    ],
                }
                etag = '"fst-fixture-songs-rollover-v8"'
            else:
                songs, etag = DEMO_SONGS, SONGS_ETAG
            if self.fixture.dense_song_detail and any(s["songId"] == "fixture-pulse" for s in songs["songs"]):
                songs = {**songs, "songs": [
                    {**s, "difficulty": {**s["difficulty"], "proGuitar": 4, "proBass": 3,
                                         "proVocals": 2, "proDrums": 3, "proCymbals": 4}}
                    if s["songId"] == "fixture-pulse" else s for s in songs["songs"]
                ]}
                etag = etag.removesuffix('"') + '-dense-detail"'
            pin = self.headers.get("X-FST-Publication-Id")
            if pin is not None and pin != str(self.fixture.publication_id):
                self._json(409, {"status": "publication_changed"})
            elif self.headers.get("If-None-Match") == etag:
                self._json(304, None, etag=etag)
            else:
                self._json(200, songs, etag=etag)
                if self.fixture.should_stop_after_songs():
                    print("Songs fixture stopped after validated catalogue", flush=True)
                    self.fixture.shutdown()
        elif match := PATH_ARTIFACT.fullmatch(path):
            song_id, instrument, difficulty, data_route = match.groups()
            pin = self.headers.get("X-FST-Publication-Id")
            query_pin = query.get("publicationId", [None])
            if pin is not None and pin != str(self.fixture.publication_id):
                self._json(409, {"status": "publication_changed"})
                return
            if (set(query) - {"generationId", "publicationId"}
                    or len(query.get("generationId", ["fixture-path-generation"])) != 1
                    or len(query_pin) != 1
                    or query_pin[0] not in (None, str(self.fixture.publication_id))):
                self._json(400, {"status": "invalid_path_query"})
                return
            if instrument not in INSTRUMENTS or instrument == "Solo_PeripheralVocals":
                self._json(400, {"status": "invalid_path_instrument"})
                return
            if difficulty not in ("easy", "medium", "hard", "expert"):
                self._json(400, {"status": "invalid_path_difficulty"})
                return
            def respond() -> None:
                if (song_id != "fixture-pulse"
                        or query.get("generationId", ["fixture-path-generation"])[0]
                            != "fixture-path-generation"
                        or difficulty in ("easy", "medium")
                        or instrument != "Solo_Guitar"):
                    self._json(404, {"status": "path_not_generated"})
                    return
                etag = f'"fst-fixture-{difficulty}-{"json" if data_route else "png"}-v1"'
                if data_route:
                    if self.headers.get("If-None-Match") == etag:
                        self._json(304, None, etag=etag)
                    else:
                        self._json(200, {
                            **PATH_DEMO,
                            "difficulty": difficulty,
                            "pathSummary": f"Two synthetic {difficulty.title()} activations",
                        }, etag=etag)
                else:
                    self._path_image(difficulty, etag)

            self._respond_after_path_hold(respond, "data" if data_route else "image")
        elif match := SONG_BAND_LEADERBOARDS_ALL.fullmatch(path):
            # Checked before the per-size route, whose pattern also matches `all`.
            account_ids = query.get("accountId", [])
            try:
                top = int(query.get("top", ["10"])[0])
            except ValueError:
                self._json(400, {"status": "invalid_query"})
                return
            if not 1 <= top <= 50 or len(account_ids) > 1:
                self._json(400, {"status": "invalid_query"})
                return
            self._json(200, _song_band_leaderboards_all(
                match.group(1), top, account_ids[0] if account_ids else None,
                dense=self.fixture.dense_song_detail and match.group(1) == "fixture-pulse",
            ))
        elif match := SONG_BAND_LEADERBOARD.fullmatch(path):
            song_id, band_type = match.groups()
            if band_type not in BAND_TYPES:
                self._json(404, {"status": "unknown_band_type"})
                return
            account_ids = query.get("accountId", [])
            try:
                top = int(query.get("top", ["25"])[0])
                offset = int(query.get("offset", ["0"])[0])
            except ValueError:
                self._json(400, {"status": "invalid_pagination"})
                return
            if not 1 <= top <= 100 or offset < 0 or len(account_ids) > 1:
                self._json(400, {"status": "invalid_pagination"})
                return
            dense = self.fixture.dense_song_detail and song_id == "fixture-pulse"
            if dense:
                all_entries = _dense_song_band_entries(band_type)
            elif song_id == "fixture-pulse" and band_type == "Band_Duets":
                # Ranks 1-29; rank 29 (page 2) is `fixture-player-1`'s band, the row
                # Song Detail appends to its Duos preview, so its jump lands on a real
                # row and the pinned footer can jump or open (#307). `--large-rankings`
                # continues to rank 75 (three pages) for bottom-chrome fade captures (#308).
                all_entries = [_song_band_leaderboard_entry(rank, band_type)
                               for rank in range(1, SELECTED_SONG_BAND_RANK)]
                all_entries.append(_selected_song_band_entry("fixture-player-1", band_type))
                if self.fixture.large_rankings:
                    all_entries.extend(_song_band_leaderboard_entry(rank, band_type)
                                       for rank in range(SELECTED_SONG_BAND_RANK + 1,
                                                         LARGE_SONG_BAND_ENTRIES + 1))
            else:
                all_entries = []
            # A `fixture-player-*` `accountId` adds that player's rank-29 band as the
            # `selectedPlayerEntry` (the service's pure-read
            # `GetSongBandLeaderboardEntryForAccount`), pinned as the page footer.
            selected = (_selected_song_band_entry(account_ids[0] if account_ids else None, band_type)
                        if all_entries and not dense else None)
            total = len(all_entries)

            entries = all_entries[offset:offset + top]
            self._json(200, {
                "songId": song_id, "bandType": band_type, "showLeaderboardEntryTotals": True,
                "count": len(entries),
                "totalEntries": total, "localEntries": total, "entries": entries,
                "selectedPlayerEntry": selected, "selectedBandEntry": None,
            })
        elif match := LEADERBOARD.fullmatch(path):
            song_id, instrument = match.groups()
            pin = self.headers.get("X-FST-Publication-Id")
            if pin is not None and pin != str(self.fixture.publication_id):
                self._json(409, {"status": "publication_changed"})
                return
            if song_id == "fixture-white" and instrument in INSTRUMENTS:
                self._json(503, {"status": "fixture_score_unavailable"})
                return
            if (instrument not in INSTRUMENTS
                    or (song_id != EDGE_SONG_ID if self.fixture.metadata_edge
                        else song_id not in ("fixture-pulse", "fixture-orbit")
                        and not (self.fixture.large_catalogue
                                 and song_id in {row["songId"] for row in LARGE_CATALOGUE_SONGS}))):
                self._json(404, {"status": "unknown_chart"})
                return
            if any(len(query.get(key, [""])) != 1 for key in ("top", "offset", "leeway")):
                self._json(400, {"status": "invalid_query"})
                return
            try:
                top = int(query.get("top", ["25"])[0])
                offset = int(query.get("offset", ["0"])[0])
                leeway = float(query["leeway"][0]) if "leeway" in query else None
            except (ValueError, IndexError):
                self._json(400, {"status": "invalid_pagination"})
                return
            if (top < 1 or top > 100 or offset < 0
                    or (leeway is not None and (not math.isfinite(leeway) or not -5 <= leeway <= 5))):
                self._json(400, {"status": "invalid_pagination"})
                return
            self.fixture.record_score_query(top, offset, leeway)
            if self.fixture.metadata_edge:
                if instrument != "Solo_Guitar":
                    self._json(404, {"status": "metadata_edge_chart_missing"})
                    return
                entries = METADATA_EDGE["leaderboard"]["entries"] if offset == 0 else []
                self._json(200, {
                    **METADATA_EDGE["leaderboard"],
                    "count": len(entries),
                    "entries": entries,
                })
                return
            demo_lead = song_id == "fixture-pulse" and instrument == "Solo_Guitar"
            paging = demo_lead and self.fixture.song_leaderboard_paging
            jumping = demo_lead and self.fixture.song_leaderboard_jump
            if jumping and offset == 75:
                time.sleep(SONG_LEADERBOARD_JUMP_PAGE_SECONDS)
            elif paging and offset > 0:
                time.sleep(SLOW_SONG_LEADERBOARD_PAGE_SECONDS)
                if offset >= SONG_LEADERBOARD_PAGING_ENTRIES - top:
                    self._json(500, {"status": "fixture_page_failed"})
                    return
            last_rank = SONG_LEADERBOARD_PAGING_ENTRIES if paging or jumping else 26
            dense = self.fixture.dense_song_detail and song_id == "fixture-pulse"
            ranks = (range(offset + 1, min(offset + top, last_rank) + 1)
                     if dense or instrument == "Solo_Guitar" else ())
            entries = [
                {
                    "accountId": f"fixture-player-{rank}",
                    "displayName": f"Fixture Player {rank}",
                    "score": 100000 - rank * 100,
                    "rank": rank,
                    **({"accuracy": 980000 - rank} if rank not in (3, 4) else {}),
                    "isFullCombo": rank % 2 == 0,
                    "stars": 5,
                    "season": 9,
                }
                for rank in ranks
            ]
            if self.fixture.long_row_text:
                entries = _with_long_row_text(entries)
            if jumping:
                for entry in entries:
                    entry["score"] += 100
                    if entry["rank"] == SONG_LEADERBOARD_JUMP_RANK:
                        entry.update(
                            accountId=SONG_LEADERBOARD_JUMP_ACCOUNT, displayName=SONG_LEADERBOARD_JUMP_NAME,
                            score=SONG_LEADERBOARD_JUMP_SCORE, accuracy=980_000,
                            season=SONG_LEADERBOARD_JUMP_SEASON,
                        )
            if (self.fixture.mismatched_shop_rollover
                    and self.fixture.publication_id == 8
                    and song_id == "fixture-pulse"
                    and instrument == "Solo_Guitar"):
                for entry in entries:
                    if entry["rank"] == 2:
                        entry["score"] = ROLLOVER_PLAYER_2_LEAD_SCORE
            total = last_rank if dense or instrument == "Solo_Guitar" else 0
            if not dense and song_id == "fixture-pulse" and instrument == "Solo_Drums":
                total = 1
                if offset == 0:
                    entries = [{
                        "accountId": "fixture-player-2",
                        "displayName": PLAYER_DEMO["profiles"]["fixture-player-2"]["displayName"],
                        "score": DRUMS_SCORE["sc"],
                        "rank": DRUMS_SCORE["rk"],
                        "accuracy": DRUMS_SCORE["acc"] * 1_000,
                        "isFullCombo": DRUMS_SCORE["fc"],
                        "stars": DRUMS_SCORE["st"],
                        "season": DRUMS_SCORE["sn"],
                    }]
            self._json(200, {
                "songId": song_id, "instrument": instrument, "count": len(entries),
                "localEntries": total, "totalEntries": total,
                "showLeaderboardEntryTotals": True, "entries": entries,
            })
            if self.fixture.should_stop_after_score(top):
                print("Scores fixture stopped after full chart", flush=True)
                self.fixture.shutdown()
        elif match := RIVALS_DETAIL.fullmatch(path):
            account_id, token, rival_id = match.groups()
            sorts = query.get("sort", ["closest"])
            limits = query.get("limit", ["0"])
            offsets = query.get("offset", ["0"])
            # The service also accepts `allowLiveFallback` (web Find Rival).
            live = query.get("allowLiveFallback", ["false"])
            if (set(query) - {"sort", "limit", "offset", "allowLiveFallback"} or len(sorts) != 1
                    or sorts[0] not in ("closest", "they_lead", "you_lead")
                    or len(limits) != 1 or len(offsets) != 1
                    or len(live) != 1 or live[0] not in ("true", "false")):
                self._json(400, {"status": "invalid_rivals_query"})
                return
            scenario = _rivals_scenario(account_id)
            if scenario in ("unavailable", "frozen"):
                self.send_response(503)
                self.send_header("Retry-After", str(RIVALS_FREEZE_RETRY_AFTER))
                self.send_header("X-Fst-Public-Read-Freeze-Reason", "scrape")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            body = _rival_detail_body(token, rival_id, scenario)
            self._json(200, _with_long_row_text(body) if self.fixture.long_row_text else body)
        elif match := RIVALS_LIST.fullmatch(path):
            account_id, token = match.groups()
            if query:
                self._json(400, {"status": "invalid_rivals_query"})
                return
            if token == "all" and not self.fixture.suggestions_ready.wait(timeout=25):
                self._json(504, {"status": "fixture_suggestions_hold_expired"})
                return
            if account_id == "fixture-riv-503":
                self.fixture.record_rivals_retry_read(f"song:{token}")
            if token == "Solo_Guitar" and (ready := self.fixture.song_rivals_ready.get(account_id)):
                if not ready.wait(timeout=25):
                    self._json(504, {"status": "fixture_song_rivals_hold_expired"})
                    return
            scenario = _rivals_scenario(account_id)
            if token == "all" and scenario == "frozen":
                self._json(200, _frozen_rivals_all(account_id))
                return
            if scenario == "unavailable":
                self.send_response(503)
                self.send_header("Retry-After", str(RIVALS_FREEZE_RETRY_AFTER))
                self.send_header("X-Fst-Public-Read-Freeze-Reason", "scrape")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            body = _rivals_list_body(token, scenario)
            self._json(200, _with_long_row_text(body) if self.fixture.long_row_text else body)
        elif match := LEADERBOARD_RIVALS_DETAIL.fullmatch(path):
            account_id, instrument, rival_id = match.groups()
            rank_bys = query.get("rankBy", ["totalscore"])
            sorts = query.get("sort", ["closest"])
            if (set(query) - {"rankBy", "sort"} or len(rank_bys) != 1 or len(sorts) != 1
                    or sorts[0] not in ("closest", "they_lead", "you_lead")):
                self._json(400, {"status": "invalid_rivals_query"})
                return
            scenario = _rivals_scenario(account_id)
            if scenario in ("unavailable", "frozen"):
                self.send_response(503)
                self.send_header("Retry-After", str(RIVALS_FREEZE_RETRY_AFTER))
                self.send_header("X-Fst-Public-Read-Freeze-Reason", "scrape")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            body = _leaderboard_rival_detail_body(instrument, rank_bys[0], rival_id, scenario)
            self._json(200, _with_long_row_text(body) if self.fixture.long_row_text else body)
        elif match := LEADERBOARD_RIVALS_LIST.fullmatch(path):
            account_id, instrument = match.groups()
            rank_bys = query.get("rankBy", ["totalscore"])
            if set(query) - {"rankBy"} or len(rank_bys) != 1:
                self._json(400, {"status": "invalid_rivals_query"})
                return
            if account_id == "fixture-riv-503":
                self.fixture.record_rivals_retry_read(f"leaderboard:{instrument}:{rank_bys[0]}")
            scenario = _rivals_scenario(account_id)
            if scenario == "unavailable":
                self.send_response(503)
                self.send_header("Retry-After", str(RIVALS_FREEZE_RETRY_AFTER))
                self.send_header("X-Fst-Public-Read-Freeze-Reason", "scrape")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            body = _leaderboard_rivals_body(instrument, rank_bys[0], scenario)
            self._json(200, _with_long_row_text(body) if self.fixture.long_row_text else body)
        else:
            self._json(404, {"status": "not_found"})

    def do_POST(self) -> None:
        """Accept fixture feedback; reject every other mutation attempt.

        Returns:
            None; a JSON response is written to the local response.
        """
        path = urlsplit(self.path).path
        self.fixture.record_request(path)
        if path == "/__fixture__/scenario":
            length = int(self.headers.get("Content-Length") or 0)
            if length <= 0 or length > 4_096:
                self._json(400, {"status": "invalid_fixture_scenario"})
                return
            try:
                payload = json.loads(self.rfile.read(length))
                scenario = payload.get("scenario")
                if scenario is not None and not isinstance(scenario, str):
                    raise ValueError("scenario")
                self._json(200, self.fixture.set_scenario(scenario))
            except (UnicodeDecodeError, json.JSONDecodeError, AttributeError, ValueError):
                self._json(400, {"status": "invalid_fixture_scenario"})
            return
        if path == "/api/feedback":
            query = parse_qs(urlsplit(self.path).query, keep_blank_values=True)
            if not self._check_optional_app_version(path, query):
                return
            self._feedback()
            return
        if path == "/__fixture__/api-error":
            query = parse_qs(urlsplit(self.path).query, keep_blank_values=True)
            try:
                state = self.fixture.configure_api_error(query)
            except ValueError:
                self._json(400, {"status": "invalid_api_error"})
            else:
                self._json(200, state)
            return
        if path == "/__fixture__/sync-fault":
            query = parse_qs(urlsplit(self.path).query, keep_blank_values=True)
            try:
                state = self.fixture.configure_sync_fault(query)
            except ValueError:
                self._json(400, {"status": "invalid_sync_fault"})
            else:
                self._json(200, state)
            return
        if path == "/__fixture__/sync-mutate":
            query = parse_qs(urlsplit(self.path).query, keep_blank_values=True)
            actions = query.get("action", ["upsert"])
            if set(query) - {"action"} or actions not in (["upsert"], ["remove"]):
                self._json(400, {"status": "invalid_fixture_query"})
            else:
                self._json(200, self.fixture.mutate_sync(actions[0]))
            return
        if path == "/__fixture__/songs-sync-mutate":
            query = parse_qs(urlsplit(self.path).query, keep_blank_values=True)
            actions = query.get("action", ["upsert"])
            if set(query) - {"action"} or actions not in (["upsert"], ["remove"]):
                self._json(400, {"status": "invalid_fixture_query"})
                return
            try:
                self._json(200, self.fixture.mutate_songs_sync(actions[0]))
            except ValueError:
                self._json(409, {"status": "songs_sync_disabled"})
            return
        if path == "/__fixture__/requests/reset":
            self._json(200, self.fixture.reset_requests())
            return
        self._json(405, {"status": "mock_is_read_only"})

    def _sync_websocket(self, query: dict[str, list[str]]) -> None:
        """Upgrade `/api/sync/ws?v=1` and send receive-only RFC 6455 hints."""
        if (
            not self.fixture.songs_sync
            or query != {"v": ["1"]}
            or self.headers.get("Upgrade", "").lower() != "websocket"
            or self.headers.get("Sec-WebSocket-Key") is None
        ):
            self._json(404, {"status": "sync_hints_unavailable"})
            return
        key = self.headers["Sec-WebSocket-Key"]
        accept = base64.b64encode(hashlib.sha1(
            (key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()
        ).digest()).decode()
        self.close_connection = True
        self.wfile.write(
            b"HTTP/1.1 101 Switching Protocols\r\n"
            b"Upgrade: websocket\r\n"
            b"Connection: Upgrade\r\n"
            + f"Sec-WebSocket-Accept: {accept}\r\n\r\n".encode()
        )
        self.wfile.flush()
        hello = self.fixture.register_sync_ws(self.connection)
        self.connection.sendall(websocket_frame(
            json.dumps(hello, separators=(",", ":")).encode()
        ))
        self.connection.settimeout(1)
        try:
            while True:
                try:
                    frame = self.connection.recv(8_192)
                except socket.timeout:
                    continue
                if not frame:
                    break
                close = bytes((0x88, 0x02)) + (1008).to_bytes(2, "big")
                self.connection.sendall(close)
                break
        except OSError:
            pass
        finally:
            self.fixture.unregister_sync_ws(self.connection)

    def _check_optional_app_version(
        self, path: str, query: dict[str, list[str]]
    ) -> bool:
        """Validate optional appVersion on /api/* and inject configured action errors."""
        is_sync = path == "/api/sync"
        if "appVersion" in query:
            versions = query["appVersion"]
            if (
                len(versions) != 1
                or len(versions[0]) > 32
                or not re.fullmatch(r"\d{1,9}(\.\d{1,9}){0,3}", versions[0])
            ):
                if not is_sync:
                    self._json(400, {
                        "errorCode": 1001,
                        "errorKey": "invalid_app_version",
                        "action": "show_unexpected_error",
                    })
                    return False
            else:
                if not is_sync:
                    query.pop("appVersion", None)
                error_state = self.fixture.api_error_state()
                mode = error_state["mode"]
                if mode == "update-app":
                    client_parts = tuple(
                        ([int(part) for part in versions[0].split(".")] + [0] * 4)[:4]
                    )
                    min_text = error_state["minAppVersion"]
                    min_parts = tuple(
                        ([int(part) for part in min_text.split(".")] + [0] * 4)[:4]
                    )
                    if client_parts < min_parts:
                        self._json(426, {
                            "errorCode": 2001,
                            "errorKey": "app_update_required",
                            "action": "update_app",
                            "minAppVersion": min_text,
                        })
                        return False
                elif mode == "unexpected":
                    self._json(500, {
                        "errorCode": 1000,
                        "errorKey": "unexpected_error",
                        "action": "show_unexpected_error",
                    })
                    return False
        else:
            error_state = self.fixture.api_error_state()
            if error_state["mode"] == "unexpected":
                self._json(500, {
                    "errorCode": 1000,
                    "errorKey": "unexpected_error",
                    "action": "show_unexpected_error",
                })
                return False
        return True

    def _sync_manifest(self, query: dict[str, list[str]]) -> None:
        """Serve the version-routed public sync envelope with strong ETags."""
        versions = query.get("appVersion", [])
        cursors = query.get("cursor", [])
        domains = query.get("domains")
        if (set(query) - {"appVersion", "cursor", "domains"} or len(versions) != 1
                or len(cursors) > 1
                or (domains is not None and (
                    len(domains) != 1
                    or len(domains[0]) > 128
                    or not 1 <= len(domains[0].split(",")) <= 8
                    or any(
                        not re.fullmatch(r"[a-z][a-z0-9-]{0,31}", token)
                        for token in domains[0].split(",")
                    )
                ))
                or not re.fullmatch(r"[0-9]{1,9}(?:\.[0-9]{1,9}){0,3}", versions[0])
                or len(versions[0]) > 32):
            self._json(400, {"status": "invalid_app_version"})
            return
        if self.fixture.sync_mode == "missing":
            self._json(404, {"status": "not_found"})
            return
        payload = self.fixture.sync_payload(
            versions[0], cursors[0] if cursors else None,
            sorted(set(domains[0].split(","))) if domains else None,
        )
        encoded = json.dumps(payload, separators=(",", ":")).encode()
        version_parts = [int(part) for part in versions[0].split(".")]
        normalized_version = ".".join(str(part) for part in (version_parts + [0] * 4)[:4])
        artwork = "artwork" in payload["domains"]
        positions = self.fixture.sync_positions(cursors[0] if cursors else None)
        registered = {"artwork", "songs"} if self.fixture.songs_sync else {"artwork"}
        known_positions = {
            domain: positions[domain]
            for domain in registered
            if domain in positions
        }
        normalized_cursor = ""
        if known_positions:
            raw = json.dumps(known_positions, separators=(",", ":")).encode()
            normalized_cursor = "s1." + base64.urlsafe_b64encode(raw).decode().rstrip("=")
        current_position = self.fixture.sync_positions(payload["cursor"]).get("artwork")
        material_lines = [
            normalized_version,
            "artwork:1:0.1.0.0:*" if artwork else "",
            f"artwork:1:{current_position}" if artwork else "",
        ]
        songs = "songs" in payload["domains"]
        if songs:
            songs_position = self.fixture.sync_positions(
                payload["cursor"]
            ).get("songs")
            material_lines += [
                "songs:1:0.1.0.0:*",
                f"songs:1:{songs_position}",
            ]
        if domains:
            canonical_domains = ",".join(sorted(set(domains[0].split(","))))
            material_lines.append("domains:" + canonical_domains)
        material_lines.append(normalized_cursor)
        material = "\n".join(material_lines)
        etag = '"s1-' + hashlib.sha256(material.encode()).hexdigest() + '"'
        candidates = [value.strip() for value in self.headers.get("If-None-Match", "").split(",")]
        unchanged = etag in candidates or "*" in candidates
        data = b"" if unchanged else encoded
        if self._respond_sync_fault(
            "manifest", None, encoded, "application/json"
        ):
            return
        self.send_response(304 if unchanged else 200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header(
            "Cache-Control", "public, max-age=0, must-revalidate"
        )
        self.send_header("Vary", "Accept-Encoding")
        self.send_header("ETag", etag)
        self.end_headers()
        if data:
            self.wfile.write(data)

    def _sync_artwork(self, sha: str) -> None:
        """Serve one immutable content-addressed artwork response."""
        data = self.fixture.sync_object(sha)
        if data is None:
            self.send_response(404)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self._respond_sync_fault(
            "artwork", self.fixture.sync_item_index(sha), data, "image/png"
        ):
            return
        etag = f'"{sha}"'
        candidates = [value.strip() for value in self.headers.get("If-None-Match", "").split(",")]
        unchanged = etag in candidates or "*" in candidates
        self.send_response(304 if unchanged else 200)
        self.send_header("Content-Type", "image/png")
        self.send_header("Content-Length", "0" if unchanged else str(len(data)))
        self.send_header("Cache-Control", "public, max-age=31536000, immutable")
        self.send_header("ETag", etag)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        if not unchanged:
            self.wfile.write(data)

    def _feedback(self) -> None:
        """Fixture for the native feedback form's ``POST /api/feedback`` (issue #78).

        Mirrors the service contract (``docs/components/in-app-feedback.md`` in the service
        repository): flat multipart text fields plus ``media`` file parts, answered with
        ``202 {"id", "status": "queued"}``. Refuses privileged or selected-profile headers.
        A title containing ``fixture-unavailable`` answers ``503 feedback_busy`` and one
        containing ``fixture-failed`` queues a job that later fails, so automation can reach
        both error states. One containing ``fixture-slow`` answers after a delay and files
        slowly (``FEEDBACK_SLOW_JOB``). Nothing is filed anywhere.

        Returns:
            None; a JSON response is written to the local response.
        """
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(min(length, 100 * 1024 * 1024)) if length > 0 else b""
        names = {name.lower() for name in self.headers.keys()}
        if "x-api-key" in names or any(name.startswith("x-fst-selected") for name in names):
            self._json(400, {"error": "Forbidden header.", "code": "invalid_form"})
            return
        if "multipart/form-data" not in (self.headers.get("Content-Type") or ""):
            self._json(400, {"error": "Submit multipart/form-data.", "code": "invalid_form"})
            return
        for field, code in (
            ("kind", "invalid_kind"), ("platform", "invalid_platform"),
            ("title", "title_required"), ("description", "description_required"),
        ):
            if f'name="{field}"'.encode() not in body:
                self._json(400, {"error": f"{field} is missing.", "code": code})
                return
        if b"fixture-unavailable" in body:
            payload = json.dumps({
                "error": "Too many reports are being processed right now.",
                "code": "feedback_busy",
            }).encode()
            self.send_response(503)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Retry-After", "60")
            self.end_headers()
            self.wfile.write(payload)
            return
        if b"fixture-slow" in body:
            global _feedback_slow_reads
            with _feedback_slow_lock:
                _feedback_slow_reads = 0
            delay = FEEDBACK_SLOW_MEDIA_UPLOAD_S if b"fixture-slow-media" in body else FEEDBACK_SLOW_UPLOAD_S
            time.sleep(delay)
            self._json(202, {"id": FEEDBACK_SLOW_JOB, "status": "queued"})
            return
        job = FEEDBACK_FAILED_JOB if b"fixture-failed" in body else FEEDBACK_FILED_JOB
        self._json(202, {"id": job, "status": "queued"})

    def _band_search(self, query: dict[str, list[str]]) -> None:
        """Serve `GET /api/bands/search?q=&page=1&pageSize=` (issue #320).

        Mirrors `BandSearchResponseDto`: members whose display name contains the query
        match; "busy" answers 503 and anything else unmatched an empty envelope.
        "band recovery" targets the Syncing Player band behind a test-controlled freeze.
        Only the first page with 1–100 rows is accepted, as natives request.

        Args:
            query: Parsed query string.
        """
        terms, pages, sizes = query.get("q", []), query.get("page", []), query.get("pageSize", [])
        if (set(query) != {"q", "page", "pageSize"} or len(terms) != 1 or pages != ["1"]
                or len(sizes) != 1 or not sizes[0].isdigit()
                or not 1 <= int(sizes[0]) <= 100
                or not 2 <= len(terms[0].strip()) <= 200):
            self._json(400, {"error": "invalid_band_search"})
            return
        term = terms[0].strip().casefold()
        if term == "busy":
            self._json(503, {"error": "band_search_unavailable"})
            return
        if term == "band recovery" and self.fixture.band_search_frozen():
            self.send_response(503)
            self.send_header("Retry-After", "8")
            self.send_header("X-Fst-Public-Read-Freeze-Reason", "scrape")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        member_term = "syncing" if term == "band recovery" else term
        results = [
            {**band, "ranking": None, "matchedInterpretationIds": [], "matchedAccountIds": []}
            for band in BAND_SEARCH_CANDIDATES
            if any(member_term in member["displayName"].casefold() for member in band["members"])
        ][:int(sizes[0])]
        if self.fixture.long_row_text:
            results = _with_long_row_text(results, titles=False)
        self._json(200, {
            "query": terms[0], "normalizedQuery": term, "bandType": None, "comboId": None,
            "rankBy": "adjusted", "page": 1, "pageSize": int(sizes[0]),
            "totalCount": len(results), "isAmbiguous": False, "needsDisambiguation": False,
            "interpretations": [], "results": results,
        })

    def _feedback_status(self, job: str) -> None:
        """Fixture for ``GET /api/feedback/{id}``: the filed job reports issue #1, the
        failed job reports ``failed``, the slow job reports ``processing`` for its first
        reads and then issue #1, and any other ID is ``404 not_found``.

        Args:
            job: Path segment after ``/api/feedback/``.

        Returns:
            None; a JSON response is written to the local response.
        """
        if job == FEEDBACK_SLOW_JOB:
            global _feedback_slow_reads
            with _feedback_slow_lock:
                _feedback_slow_reads += 1
                processing = _feedback_slow_reads <= FEEDBACK_SLOW_READS
            if processing:
                self._json(200, {"id": job, "status": "processing", "attachments": []})
                return
            job = FEEDBACK_FILED_JOB
        if job == FEEDBACK_FILED_JOB:
            self._json(200, {
                "id": job, "status": "submitted", "issueNumber": 1,
                "attachments": [],
            })
        elif job == FEEDBACK_FAILED_JOB:
            self._json(200, {
                "id": job, "status": "failed", "error": "fixture failure", "attachments": [],
            })
        else:
            self._json(404, {"error": "Feedback submission not found.", "code": "not_found"})

    def log_message(self, format: str, *args: object) -> None:
        """Avoid logging player identifiers or request URLs in automation output.

        Args:
            format: Server-provided log format (intentionally not printed).
            args: Request data (intentionally not printed).

        Returns:
            None; test responses and exceptions remain observable to callers.
        """

    # endregion


def main() -> None:
    """Bind the fixture server to loopback and serve until explicitly stopped.

    Returns:
        None; the command remains attached to the current development session.
    """
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--port", type=int, default=8765,
        help="0 asks the OS for a free loopback port (see the printed ready line)",
    )
    parser.add_argument("--unpinned", action="store_true")
    parser.add_argument("--rollover-on-read", type=int)
    parser.add_argument("--rollover-on-command", action="store_true")
    parser.add_argument("--mismatched-shop-rollover", action="store_true")
    parser.add_argument("--fail-first-white-catalogue", action="store_true")
    parser.add_argument("--stop-after-first-songs", action="store_true")
    parser.add_argument("--stop-after-first-score", action="store_true")
    parser.add_argument("--stop-after-first-shop", action="store_true")
    parser.add_argument("--metadata-edge", action="store_true")
    parser.add_argument(
        "--large-rankings", action="store_true",
        help="pad rankings to 1,200 accounts / 600 teams (and the fixture-pulse Duos band board to 75 rows) "
             "for multi-page pager captures",
    )
    parser.add_argument(
        "--large-catalogue", action="store_true",
        help="append 108 synthetic songs (#, A-Z) for scrolling/section-index captures",
    )
    parser.add_argument(
        "--dense-suggestions", action="store_true",
        help="with --large-catalogue, select 108 scored songs, four cover motifs, and 0-160 ms loopback art arrivals",
    )
    parser.add_argument(
        "--distinct-suggestions-art", action="store_true",
        help="with --dense-suggestions, serve 108 distinct generated per-song PNG cache keys",
    )
    parser.add_argument(
        "--long-titles", action="store_true",
        help="retitle fixture-pulse wider than any bar for pinned-title width journeys",
    )
    parser.add_argument(
        "--long-row-text", action="store_true",
        help="widen synthetic song, player and rival rows for native truncation captures",
    )
    parser.add_argument(
        "--service-info-discovery", action="store_true",
        help="serve an updating Service Info body in the registered-band discovery phase",
    )
    parser.add_argument(
        "--shop-dense", action="store_true",
        help="add a third Shop offer for physical grid-density measurement",
    )
    parser.add_argument(
        "--sync",
        choices=("enabled", "missing", "partial", "unavailable", "delta"),
        default="enabled",
    )
    parser.add_argument(
        "--songs-sync", action="store_true",
        help="enable the opt-in Songs sync domain and /api/sync/ws hints",
    )
    parser.add_argument(
        "--sync-fault", choices=SYNC_FAULT_MODES, default="none",
        help="fail the first Sync manifest/artwork request with the selected fault",
    )
    parser.add_argument(
        "--scenario", choices=FAULT_SCENARIOS,
        help="start with one deterministic architectural fault scenario",
    )
    board_modes = parser.add_mutually_exclusive_group()
    board_modes.add_argument(
        "--dense-song-detail", action="store_true",
        help="fixture-pulse: nine solo top tens, three band top tens with complete rosters, and their full boards",
    )
    board_modes.add_argument(
        "--song-leaderboard-paging", action="store_true",
        help="fixture-pulse Lead: four pages, later pages slow, the last one fails (500)",
    )
    board_modes.add_argument(
        "--song-leaderboard-jump", action="store_true",
        help="fixture-pulse Lead: a delayed successful page 4 holds the fixture-page-jump account",
    )
    args = parser.parse_args()
    if not 0 <= args.port <= 65535:
        parser.error("port must be between 0 (OS-assigned) and 65535")
    if args.rollover_on_read is not None and args.rollover_on_read < 2:
        parser.error("rollover-on-read must be at least 2")
    if args.dense_suggestions and not args.large_catalogue:
        parser.error("dense Suggestions requires --large-catalogue")
    if args.distinct_suggestions_art and not args.dense_suggestions:
        parser.error("distinct Suggestions art requires --dense-suggestions")
    one_shot_count = sum((
        args.stop_after_first_songs, args.stop_after_first_score,
        args.stop_after_first_shop,
    ))
    if one_shot_count:
        if not args.unpinned:
            parser.error("one-shot offline fixtures require --unpinned")
        if one_shot_count > 1:
            parser.error("choose one endpoint for the one-shot connection loss")
    if args.mismatched_shop_rollover and not args.rollover_on_command:
        parser.error("mismatched Shop rollover needs an explicit command")
    if args.rollover_on_command and (
        args.unpinned == args.mismatched_shop_rollover
        or args.rollover_on_read is not None
        or one_shot_count or args.fail_first_white_catalogue or args.metadata_edge
    ):
        parser.error("command rollover requires a separate persistent fixture mode")
    with FixtureServer(
        ("127.0.0.1", args.port), FixtureHandler,
        unpinned=args.unpinned, rollover_on_read=args.rollover_on_read,
        rollover_on_command=args.rollover_on_command,
        mismatched_shop_rollover=args.mismatched_shop_rollover,
        fail_first_white_catalogue=args.fail_first_white_catalogue,
        stop_after_first_songs=args.stop_after_first_songs,
        stop_after_first_score=args.stop_after_first_score,
        stop_after_first_shop=args.stop_after_first_shop,
        metadata_edge=args.metadata_edge,
        large_rankings=args.large_rankings,
        large_catalogue=args.large_catalogue,
        long_titles=args.long_titles,
        long_row_text=args.long_row_text,
        service_info_discovery=args.service_info_discovery,
        shop_dense=args.shop_dense,
        dense_suggestions=args.dense_suggestions,
        distinct_suggestions_art=args.distinct_suggestions_art,
        song_leaderboard_paging=args.song_leaderboard_paging,
        song_leaderboard_jump=args.song_leaderboard_jump,
        dense_song_detail=args.dense_song_detail,
        sync=args.sync,
        songs_sync=args.songs_sync,
        sync_fault=args.sync_fault,
        scenario=args.scenario,
    ) as server:
        print(f"Local test fixture service on 127.0.0.1:{server.server_port}", flush=True)
        server.serve_forever()


if __name__ == "__main__":
    main()

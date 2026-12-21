"""Exercise fixture pinning and prevent accidental live-style mutation."""

import base64
import hashlib
import json
import socket
import threading
import time
import unittest
import zlib
from concurrent.futures import ThreadPoolExecutor, TimeoutError as FutureTimeoutError
from http.client import IncompleteRead, RemoteDisconnected
from pathlib import Path
from unittest.mock import patch
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

from tools.mac_perf import probe_environment
from tools.mock_service import (
    DEMO_SONGS, DENSE_SUGGESTIONS_ACCOUNT, FEEDBACK_SLOW_READS, FEEDBACK_SLOW_UPLOAD_S,
    FixtureHandler, FixtureServer, ROOT, RIVALS_FREEZE_RETRY_AFTER,
    dense_suggestions_profile, fixture_artwork, fixture_path_image,
    fixture_suggestions_artwork,
    _band_detail, _band_ranking_entry, _ranking_entry, _song_band_leaderboard_entry,
)


class MockServiceTests(unittest.TestCase):
    """Use a dynamic loopback port so tests cannot target the live service."""

    def setUp(self):
        """Start one isolated, read-only fixture listener."""
        self.server = FixtureServer(("127.0.0.1", 0), FixtureHandler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        """Stop the named test server and release its bound port."""
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)

    def test_mac_player_bands_probe_opens_a_full_page_with_a_pager(self):
        """The measured roster must scroll and show paging controls, not the empty-account state."""
        env = probe_environment({}, self.base, Path("/tmp/fst-mac-perf-example"), "player-bands")
        route, account = env["FST_DEBUG_ROUTE"].split(":")
        self.assertEqual(route, "playerBands")
        self.assertEqual(account, env["FST_DEBUG_PROFILE"].split(":")[0])
        self.assertNotIn("FST_DEBUG_ANONYMOUS", env)
        with urlopen(f"{self.base}/api/player/{account}/bands?group=all&page=1&pageSize=25") as response:
            result = json.load(response)
        self.assertEqual(len(result["entries"]), 25)
        self.assertGreater(result["totalCount"], 25)

    def test_publication_and_catalogue_etag(self):
        """Catalogue ETags and generation pins reproduce offline-client semantics."""
        with urlopen(self.base + "/__fixture__/health") as response:
            identity = json.load(response)
        self.assertTrue(identity["ready"])
        self.assertEqual(identity["options"], {
            "unpinned": False, "rolloverOnRead": None,
            "rolloverOnCommand": False,
            "mismatchedShopRollover": False,
            "failFirstWhiteCatalogue": False,
            "stopAfterFirstSongs": False,
            "stopAfterFirstScore": False,
            "stopAfterFirstShop": False,
            "metadataEdge": False,
            "largeRankings": False,
            "largeCatalogue": False,
            "longTitles": False,
            "longRowText": False,
            "serviceInfoDiscovery": False,
            "shopDense": False,
            "denseSuggestions": False,
            "distinctSuggestionsArt": False,
            "songLeaderboardPaging": False,
            "songLeaderboardJump": False,
            "denseSongDetail": False,
            "sync": "enabled",
            "songsSync": False,
            "syncFault": "none",
            "scenario": None,
        })
        self.assertEqual(set(identity["sourceHashes"]), {
            "tools/mock_service.py",
            "contracts/fixtures/publication.json",
            "contracts/fixtures/songs-empty.json",
            "contracts/fixtures/songs-demo.json",
            "contracts/fixtures/path-demo.json",
            "contracts/fixtures/shop-demo.json",
            "contracts/fixtures/player-demo.json",
            "contracts/fixtures/player-rank-history-demo.json",
            "contracts/fixtures/metadata-edge.json",
            "contracts/fixtures/rivals-list-demo.json",
            "contracts/fixtures/leaderboard-rivals-demo.json",
            "contracts/fixtures/rival-detail-demo.json",
            "contracts/fixtures/leaderboard-rival-detail-demo.json",
        })
        for name, digest in identity["sourceHashes"].items():
            self.assertEqual(
                digest, hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
            )
        with urlopen(self.base + "/api/publication") as response:
            self.assertEqual(json.load(response)["publicationId"], 7)
        with urlopen(self.base + "/api/songs") as response:
            catalogue = json.load(response)
            self.assertEqual(catalogue["count"], 2)
            self.assertEqual(catalogue["songs"][0]["songId"], "fixture-pulse")
            etag = response.headers["ETag"]
        request = Request(self.base + "/api/songs", headers={"If-None-Match": etag})
        with self.assertRaises(HTTPError) as error:
            urlopen(request)
        self.assertEqual(error.exception.code, 304)
        self.assertEqual(error.exception.headers["X-FST-Publication-Id"], "7")
        with urlopen(self.base + "/api/songs?scenario=empty") as response:
            self.assertEqual(json.load(response)["count"], 0)

    def test_sync_manifest_objects_mutation_and_request_evidence(self):
        """The sync fixture is versioned, immutable, resettable and keyless."""
        with urlopen(self.base + "/api/sync?appVersion=2612.13.01") as response:
            manifest = json.load(response)
            etag = response.headers["ETag"]
        self.assertEqual(manifest["syncVersion"], 1)
        self.assertEqual(manifest["domains"]["artwork"]["status"], "ready")
        self.assertTrue(manifest["domains"]["artwork"]["reset"])
        first = manifest["domains"]["artwork"]["items"][0]
        with urlopen(self.base + first["url"]) as response:
            data = response.read()
            self.assertIn("immutable", response.headers["Cache-Control"])
            self.assertEqual(hashlib.sha256(data).hexdigest(), first["sha256"])
        request = Request(
            self.base + "/api/sync?appVersion=2612.13.01",
            headers={"If-None-Match": etag},
        )
        with self.assertRaises(HTTPError) as error:
            urlopen(request)
        self.assertEqual(error.exception.code, 304)
        with urlopen(self.base + "/__fixture__/requests?prefix=/api/sync") as response:
            self.assertEqual(json.load(response)["count"], 3)
        with urlopen(Request(
            self.base + "/__fixture__/requests/reset", method="POST"
        )) as response:
            self.assertTrue(json.load(response)["reset"])
        with urlopen(self.base + "/__fixture__/requests?prefix=/api/sync") as response:
            self.assertEqual(json.load(response)["count"], 0)
        mutation = Request(self.base + "/__fixture__/sync-mutate", method="POST")
        with urlopen(mutation) as response:
            changed = json.load(response)["item"]
        self.assertEqual(changed["raw"], first["raw"])
        self.assertNotEqual(changed["sha256"], first["sha256"])

    def test_opt_in_songs_domain_digests_and_delta_mutation(self):
        """Songs remain opt-in, use service item SHAs and advance independently."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler, songs_sync=True
        ) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            base = f"http://127.0.0.1:{server.server_port}"
            try:
                with urlopen(base + "/api/sync?appVersion=1.0") as response:
                    self.assertNotIn("songs", json.load(response)["domains"])
                with urlopen(
                    base + "/api/sync?appVersion=1.0&domains=songs"
                ) as response:
                    first = json.load(response)
                domain = first["domains"]["songs"]
                self.assertTrue(domain["reset"])
                self.assertEqual(domain["totalCount"], 2)
                items = {
                    item["songId"]: item["sha256"] for item in domain["items"]
                }
                lines = "".join(
                    f"{song_id}\t{items[song_id]}\n"
                    for song_id in sorted(items, key=lambda value: value.encode())
                )
                self.assertEqual(
                    domain["manifestDigest"],
                    hashlib.sha256(lines.encode()).hexdigest(),
                )
                with urlopen(Request(
                    base + "/__fixture__/songs-sync-mutate",
                    method="POST",
                )) as response:
                    changed = json.load(response)["item"]
                path = (
                    base + "/api/sync?appVersion=1.0&domains=songs&cursor="
                    + first["cursor"]
                )
                with urlopen(path) as response:
                    delta = json.load(response)["domains"]["songs"]
                self.assertFalse(delta["reset"])
                self.assertEqual(len(delta["items"]), 1)
                self.assertEqual(
                    delta["items"][0]["songId"], changed["songId"]
                )
            finally:
                server.shutdown()
                thread.join(timeout=2)

    def test_sync_websocket_handshake_hello_and_receive_only_policy(self):
        """The stdlib mock performs RFC 6455 upgrade and emits one bounded hint."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler, songs_sync=True
        ) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                with socket.create_connection(
                    ("127.0.0.1", server.server_port), timeout=5
                ) as client:
                    key = base64.b64encode(b"fixture-websocket").decode()
                    client.sendall((
                        "GET /api/sync/ws?v=1 HTTP/1.1\r\n"
                        "Host: fixture\r\n"
                        "Upgrade: websocket\r\n"
                        "Connection: Upgrade\r\n"
                        f"Sec-WebSocket-Key: {key}\r\n"
                        "Sec-WebSocket-Version: 13\r\n\r\n"
                    ).encode())
                    received = b""
                    while b"\r\n\r\n" not in received:
                        received += client.recv(4_096)
                    headers, frame = received.split(b"\r\n\r\n", 1)
                    self.assertIn(b"101 Switching Protocols", headers)
                    while len(frame) < 2:
                        frame += client.recv(4_096)
                    length = frame[1] & 0x7f
                    offset = 2
                    if length == 126:
                        while len(frame) < 4:
                            frame += client.recv(4_096)
                        length = int.from_bytes(frame[2:4], "big")
                        offset = 4
                    while len(frame) < offset + length:
                        frame += client.recv(4_096)
                    hello = json.loads(frame[offset:offset + length])
                    self.assertEqual(hello["type"], "sync_hello")
                    self.assertIn("songs", hello["domains"])
                    self.assertLessEqual(len(frame[offset:offset + length]), 1_024)
            finally:
                server.shutdown()
                thread.join(timeout=2)

    def test_sync_domain_query_rejects_empty_and_oversized_tokens(self):
        """Multi-domain selection is strict and opt-in."""
        for query in ("domains=", "domains=a,,b", "domains=A", "domains=" + "a" * 33):
            with self.subTest(query=query), self.assertRaises(HTTPError) as error:
                urlopen(self.base + "/api/sync?appVersion=1.0&" + query)
            self.assertEqual(error.exception.code, 400)

    def test_sync_rejects_invalid_version_and_sha(self):
        """Malformed client-built segments fail before any object access."""
        for path in (
            "/api/sync",
            "/api/sync?appVersion=nope",
            "/api/sync/artwork/not-a-sha",
        ):
            with self.subTest(path=path), self.assertRaises(HTTPError) as error:
                urlopen(self.base + path)
            self.assertEqual(error.exception.code, 400)

    def test_sync_fault_controller_covers_every_runtime_mode(self):
        """Runtime Sync faults preserve status, headers and malformed wire shapes."""
        def configure(**values):
            query = "&".join(f"{key}={value}" for key, value in values.items())
            with urlopen(
                Request(self.base + "/__fixture__/sync-fault?" + query, method="POST")
            ) as response:
                return json.load(response)

        with urlopen(self.base + "/__fixture__/sync-fault") as response:
            self.assertEqual(json.load(response)["mode"], "none")
        with urlopen(
            self.base + "/__fixture__/sync-fault?mode=flaky-500&target=manifest"
        ) as response:
            self.assertEqual(json.load(response)["mode"], "flaky-500")
        with self.assertRaises(HTTPError) as failure:
            urlopen(self.base + "/api/sync?appVersion=1.0")
        self.assertEqual(failure.exception.code, 500)
        with urlopen(self.base + "/api/sync?appVersion=1.0") as response:
            self.assertEqual(json.load(response)["syncVersion"], 1)

        configure(mode="slow", target="manifest", delayMs=30, failCount=0)
        started = time.monotonic()
        with urlopen(self.base + "/api/sync?appVersion=1.0") as response:
            self.assertEqual(json.load(response)["syncVersion"], 1)
        self.assertGreaterEqual(time.monotonic() - started, 0.02)
        configure(mode="none")

        configure(mode="connection-reset", target="manifest")
        with self.assertRaises((URLError, IncompleteRead, RemoteDisconnected)):
            urlopen(self.base + "/api/sync?appVersion=1.0")
        configure(mode="timeout", target="manifest", delayMs=1)
        with self.assertRaises((URLError, IncompleteRead, RemoteDisconnected)):
            urlopen(self.base + "/api/sync?appVersion=1.0")
        for mode, status in (
            ("rate-limit", 429), ("service-unavailable", 503),
        ):
            configure(
                mode=mode, target="manifest", retryAfter=17, failCount=1
            )
            with self.subTest(mode=mode), self.assertRaises(HTTPError) as failure:
                urlopen(self.base + "/api/sync?appVersion=1.0")
            self.assertEqual(failure.exception.code, status)
            self.assertEqual(failure.exception.headers["Retry-After"], "17")
        configure(mode="captive-portal", target="manifest")
        with urlopen(self.base + "/api/sync?appVersion=1.0") as response:
            self.assertTrue(response.headers["Content-Type"].startswith("text/html"))
        configure(mode="manifest-corrupt", target="manifest")
        with urlopen(self.base + "/api/sync?appVersion=1.0") as response:
            with self.assertRaises(json.JSONDecodeError):
                json.load(response)

        with urlopen(self.base + "/api/sync?appVersion=1.0") as response:
            item = json.load(response)["domains"]["artwork"]["items"][0]
        configure(
            mode="corrupt-sha", target="artwork", itemIndex=0, failCount=1
        )
        with urlopen(self.base + item["url"]) as response:
            corrupt = response.read()
        self.assertNotEqual(hashlib.sha256(corrupt).hexdigest(), item["sha256"])
        configure(
            mode="truncated-image", target="artwork", itemIndex=0, failCount=1
        )
        with urlopen(self.base + item["url"]) as response:
            with self.assertRaises(IncompleteRead):
                response.read()
        configure(
            mode="captive-portal", target="art", itemIndex=0, failCount=1
        )
        with urlopen(self.base + "/__fixture__/art/pulse.png") as response:
            self.assertTrue(response.headers["Content-Type"].startswith("text/html"))

        configure(mode="flaky-500", target="manifest", failCount=2, failEvery=2)
        urlopen(self.base + "/api/sync?appVersion=1.0").close()
        with self.assertRaises(HTTPError) as failure:
            urlopen(self.base + "/api/sync?appVersion=1.0")
        self.assertEqual(failure.exception.code, 500)
        with self.assertRaises(ValueError):
            self.server.configure_sync_fault({"mode": ["unknown"]})

    def test_sync_routes_versions_and_resets_invalid_cursors(self):
        """Version routing and malformed cursor resets match the service."""
        with urlopen(self.base + "/api/sync?appVersion=0.0.1") as response:
            payload = json.load(response)
        self.assertEqual(payload["domains"], {})
        self.assertEqual(payload["cursor"], "s1.e30")
        for value in ([], {"artwork": "k3f9x.999"}, {"artwork": "other.1"}):
            cursor = "s1." + base64.urlsafe_b64encode(
                json.dumps(value).encode()
            ).decode().rstrip("=")
            with self.subTest(cursor=cursor), urlopen(
                self.base + "/api/sync?appVersion=1.0&cursor=" + cursor
            ) as response:
                self.assertTrue(json.load(response)["domains"]["artwork"]["reset"])

    def test_sync_delta_and_etag_match_server_semantics(self):
        """An up-to-date cursor has no changes; later mutations retain total counts."""
        with urlopen(self.base + "/api/sync?appVersion=1.0") as response:
            initial = json.load(response)
            etag = response.headers["ETag"]
        material = "1.0.0.0\nartwork:1:0.1.0.0:*\nartwork:1:k3f9x.1\n"
        self.assertEqual(etag, '"s1-' + hashlib.sha256(material.encode()).hexdigest() + '"')
        cursor = initial["cursor"]
        path = self.base + "/api/sync?appVersion=1.0&cursor=" + cursor
        with urlopen(path) as response:
            domain = json.load(response)["domains"]["artwork"]
        self.assertFalse(domain["reset"])
        self.assertEqual(domain["items"], [])
        self.assertEqual(domain["readyCount"], 2)
        with urlopen(Request(self.base + "/__fixture__/sync-mutate", method="POST")):
            pass
        with urlopen(path) as response:
            domain = json.load(response)["domains"]["artwork"]
        self.assertEqual(len(domain["items"]), 1)
        self.assertEqual(domain["readyCount"], 2)
        with urlopen(Request(self.base + "/__fixture__/sync-mutate?action=remove", method="POST")):
            pass
        with urlopen(path) as response:
            domain = json.load(response)["domains"]["artwork"]
        self.assertEqual(domain["items"], [])
        self.assertEqual(domain["removed"], ["fixture-pulse"])

    def test_sync_rollout_modes_are_explicit(self):
        """Rollout fixtures distinguish 404, unavailable, partial and delta."""
        for mode, status, domain_status in (
            ("missing", 404, None),
            ("unavailable", 200, "unavailable"),
            ("partial", 200, "partial"),
            ("delta", 200, "ready"),
        ):
            with self.subTest(mode=mode):
                server = FixtureServer(
                    ("127.0.0.1", 0), FixtureHandler, sync=mode
                )
                thread = threading.Thread(target=server.serve_forever, daemon=True)
                thread.start()
                try:
                    base = f"http://127.0.0.1:{server.server_port}"
                    if status == 404:
                        with self.assertRaises(HTTPError) as error:
                            urlopen(base + "/api/sync?appVersion=1.0")
                        self.assertEqual(error.exception.code, status)
                    else:
                        with urlopen(base + "/api/sync?appVersion=1.0") as response:
                            payload = json.load(response)
                        self.assertEqual(
                            payload["domains"]["artwork"]["status"],
                            domain_status,
                        )
                finally:
                    server.shutdown()
                    server.server_close()
                    thread.join(timeout=2)

    def test_refresh_read_counts_are_scoped_to_the_three_targets(self):
        """Only matching loopback reads increment the refresh journey counters."""
        for path in (
            "/api/songs",
            "/api/rankings/Solo_Guitar?page=1&pageSize=10",
            "/api/rankings/bands/Band_Duets?teamKey=fixture-team-1&page=1&pageSize=1",
            "/api/rankings/bands/Band_Duets?page=1&pageSize=10",
        ):
            with urlopen(self.base + path) as response:
                self.assertEqual(response.status, 200)
        with urlopen(self.base + "/__fixture__/refresh-test-reads") as response:
            self.assertEqual(json.load(response), {"songs": 1, "lead": 1, "bandDetail": 1})
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base + "/__fixture__/refresh-test-reads?reset=1")
        self.assertEqual(error.exception.code, 400)

    def test_songs_hold_blocks_only_catalogue_until_release(self):
        """The explicit Songs hold leaves other reads live and releases pending requests."""
        for query in ("", "?phase=invalid", "?phase=hold&extra=1"):
            with self.assertRaises(HTTPError) as error:
                urlopen(self.base + "/__fixture__/hold-songs" + query)
            self.assertEqual(error.exception.code, 400)
        with urlopen(self.base + "/__fixture__/hold-songs?phase=hold") as response:
            self.assertEqual(json.load(response), {"phase": "hold"})
        with ThreadPoolExecutor(max_workers=1) as pool:
            future = pool.submit(urlopen, self.base + "/api/songs")
            try:
                deadline = time.monotonic() + 3
                reads = 0
                while reads == 0 and time.monotonic() < deadline:
                    with urlopen(self.base + "/__fixture__/refresh-test-reads") as response:
                        reads = json.load(response)["songs"]
                    if reads == 0:
                        time.sleep(0.01)
                self.assertEqual(reads, 1)
                with urlopen(self.base + "/api/publication") as response:
                    self.assertEqual(json.load(response)["publicationId"], 7)
                self.assertFalse(future.done())
            finally:
                with urlopen(self.base + "/__fixture__/hold-songs?phase=release") as response:
                    self.assertEqual(json.load(response), {"phase": "release"})
            with future.result(timeout=3) as response:
                self.assertEqual(json.load(response)["count"], 2)

    def test_suggestions_and_band_rankings_holds_are_scoped_and_releasable(self):
        """Each bounded hold parks its intended read without blocking unrelated endpoints."""
        cases = (
            ("suggestions", "/api/player/fixture-riv/rivals/all", "/api/player/fixture-riv/rivals/Solo_Guitar"),
            ("band-rankings", "/api/rankings/bands/Band_Duets?page=1&pageSize=25",
             "/api/rankings/bands/Band_Duets?page=1&pageSize=10"),
        )
        for name, held_path, free_path in cases:
            with self.subTest(name=name):
                control = self.base + "/__fixture__/hold-" + name
                for query in ("", "?phase=invalid", "?phase=hold&extra=1", "?phase=hold&phase=release"):
                    with self.assertRaises(HTTPError) as error:
                        urlopen(control + query)
                    self.assertEqual(error.exception.code, 400)
                with urlopen(control + "?phase=hold") as response:
                    self.assertEqual(json.load(response), {"phase": "hold"})
                ready = (self.server.suggestions_ready if name == "suggestions"
                         else self.server.band_rankings_ready)
                started = threading.Event()
                original_wait = ready.wait

                def observed_wait(timeout):
                    started.set()
                    return original_wait(timeout)

                with patch.object(ready, "wait", side_effect=observed_wait), ThreadPoolExecutor(max_workers=1) as pool:
                    future = pool.submit(urlopen, self.base + held_path)
                    try:
                        self.assertTrue(started.wait(timeout=3))
                        with urlopen(self.base + free_path) as response:
                            self.assertEqual(response.status, 200)
                        with self.assertRaises(FutureTimeoutError):
                            future.result(timeout=0.2)
                    finally:
                        with urlopen(control + "?phase=release") as response:
                            self.assertEqual(json.load(response), {"phase": "release"})
                    with future.result(timeout=3) as response:
                        self.assertEqual(response.status, 200)

    def test_suggestions_and_band_rankings_hold_expiry_returns_504(self):
        """Expired holds fail explicitly rather than serving successful responses."""
        cases = (
            (self.server.suggestions_ready, "/api/player/fixture-riv/rivals/all",
             "fixture_suggestions_hold_expired"),
            (self.server.band_rankings_ready, "/api/rankings/bands/Band_Duets?pageSize=25",
             "fixture_band_rankings_hold_expired"),
        )
        for ready, path, status in cases:
            with self.subTest(path=path), patch.object(ready, "wait", return_value=False):
                with self.assertRaises(HTTPError) as error:
                    urlopen(self.base + path)
                self.assertEqual(error.exception.code, 504)
                self.assertEqual(json.load(error.exception)["status"], status)

    def test_dense_suggestions_fixture_has_realistic_scored_rows_and_staggered_art(self):
        """The opt-in loopback case has bounded score and artwork arrival variety."""
        profile = dense_suggestions_profile()
        self.assertEqual(profile["accountId"], DENSE_SUGGESTIONS_ACCOUNT)
        self.assertEqual(profile["totalScores"], 432)
        self.assertEqual(len({score["ins"] for score in profile["scores"]}), 9)
        self.assertEqual(len({score["si"] for score in profile["scores"]}), 108)
        server = FixtureServer(
            ("127.0.0.1", 0), FixtureHandler,
            large_catalogue=True, dense_suggestions=True,
        )
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            base = f"http://127.0.0.1:{server.server_port}"
            with urlopen(base + "/api/songs") as response:
                songs = json.load(response)
            with urlopen(base + f"/api/player/{DENSE_SUGGESTIONS_ACCOUNT}") as response:
                selected = json.load(response)
            self.assertEqual(songs["count"], 110)
            paths = {song["albumArt"] for song in songs["songs"][2:]}
            self.assertGreaterEqual(len(paths), 20)
            self.assertEqual(len(selected["scores"]), 432)
            with urlopen(base + "/__fixture__/art/pulse.png?delayMs=0") as response:
                self.assertEqual(response.status, 200)
                self.assertEqual(response.headers["Content-Type"], "image/png")
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=2)
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base + "/__fixture__/art/pulse.png?delayMs=40")
        self.assertEqual(error.exception.code, 400)

    def test_dense_suggestions_distinct_art_has_108_decodable_cache_keys(self):
        """The production-shaped variant emits 108 unique PNG payloads and URLs."""
        server = FixtureServer(
            ("127.0.0.1", 0), FixtureHandler,
            large_catalogue=True, dense_suggestions=True,
            distinct_suggestions_art=True,
        )
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            base = f"http://127.0.0.1:{server.server_port}"
            with urlopen(base + "/api/songs") as response:
                songs = json.load(response)["songs"][2:]
            paths = [song["albumArt"] for song in songs]
            self.assertEqual(len(set(paths)), 108)
            self.assertEqual(
                len(set(
                    hashlib.sha256(fixture_suggestions_artwork(index)).digest()
                    for index in range(1, 109)
                )),
                108,
            )
            for path in (paths[0], paths[-1]):
                with urlopen(base + path) as response:
                    data = response.read()
                self.assertTrue(data.startswith(b"\x89PNG\r\n\x1a\n"))
                offset = 8
                compressed = b""
                while offset < len(data):
                    length = int.from_bytes(data[offset:offset + 4], "big")
                    kind = data[offset + 4:offset + 8]
                    payload = data[offset + 8:offset + 8 + length]
                    if kind == b"IDAT":
                        compressed += payload
                    offset += 12 + length
                scanlines = zlib.decompress(compressed)
                self.assertEqual(len(scanlines), 128 * (1 + 128 * 4))
                pixels = {
                    tuple(scanlines[row + 1 + column:row + 5 + column])
                    for row in range(0, len(scanlines), 513)
                    for column in range(0, 512, 4)
                }
                self.assertGreater(len(pixels), 16)
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=2)
        with self.assertRaises(HTTPError) as error:
            urlopen(
                self.base
                + "/__fixture__/art/suggestion-1.png?delayMs=40"
            )
        self.assertEqual(error.exception.code, 400)

    def test_service_info_and_version_are_idle_operational_reads(self):
        """Settings Service Info reads an idle, unfrozen contract-2 body and a version."""
        with urlopen(self.base + "/api/service-info") as response:
            info = json.load(response)
        self.assertEqual(info["contractVersion"], 2)
        self.assertEqual(info["currentUpdate"]["status"], "idle")
        self.assertFalse(info["publication"]["publicReadsFrozen"])
        self.assertEqual(info["workerStatus"]["status"], "online")
        with urlopen(self.base + "/api/version") as response:
            self.assertEqual(json.load(response), {"version": "fixture"})

    def test_band_search_freeze_only_blocks_the_recovery_query(self):
        """A synthetic freeze carries countdown metadata and recovers in place."""
        control = self.base + "/__fixture__/band-search-freeze?phase="
        query = self.base + "/api/bands/search?page=1&pageSize=10&q="
        with urlopen(control + "freeze"), self.assertRaises(HTTPError) as error:
            urlopen(query + "band%20recovery")
        self.assertEqual(error.exception.code, 503)
        self.assertEqual(error.exception.headers["X-Fst-Public-Read-Freeze-Reason"], "scrape")
        self.assertEqual(error.exception.headers["Retry-After"], "8")
        with urlopen(query + "Syncing") as response:
            available = json.load(response)["results"]
        self.assertEqual(len(available), 1)
        with urlopen(control + "recover"), urlopen(query + "band%20recovery") as response:
            self.assertEqual(json.load(response)["results"], available)

    def test_rival_detail_accepts_the_web_query_shape(self):
        """Rival detail takes the web's `limit=0&sort=closest[&allowLiveFallback=true]` (#95)."""
        detail = self.base + "/api/player/fixture-riv/rivals/03/f1c749eb07c32578cfa3e59ec38c03a8"
        for query in ("?limit=0&sort=closest", "?limit=0&sort=closest&allowLiveFallback=true"):
            with urlopen(detail + query) as response:
                self.assertEqual(json.load(response)["combo"], "03")
        for query in ("?limit=0&sort=closest&allowLiveFallback=maybe", "?limit=0&sort=closest&extra=1"):
            with self.assertRaises(HTTPError) as error:
                urlopen(detail + query)
            self.assertEqual(error.exception.code, 400)

    def test_frozen_rivals_scenario_freezes_detail_but_serves_rivals_all(self):
        """`-frozen`: detail reads answer the freeze's 503; lists and `/rivals/all` answer (#95, #444)."""
        player = self.base + "/api/player/fixture-riv-frozen"
        for detail in ("/rivals/03/frozenrival9?limit=0&sort=closest",
                       "/leaderboard-rivals/Solo_Guitar/frozenrival9?rankBy=totalscore&sort=closest"):
            with self.assertRaises(HTTPError) as error:
                urlopen(player + detail)
            self.assertEqual(error.exception.code, 503)
            self.assertEqual(error.exception.headers["X-Fst-Public-Read-Freeze-Reason"], "scrape")
        with urlopen(player + "/rivals/03") as response:
            self.assertEqual(json.load(response)["combo"], "03")
        with urlopen(player + "/rivals/all") as response:
            body = json.load(response)
        self.assertEqual(body["accountId"], "fixture-riv-frozen")
        self.assertEqual(body["songs"], ["fixture-pulse", "fixture-orbit"])
        rival = body["combos"][0]["above"][0]
        self.assertEqual((rival["accountId"], rival["displayName"]), ("frozenrival9", "Rival Nine"))
        self.assertEqual([(s["s"], s["i"]) for s in rival["samples"]],
                         [(0, "Solo_Guitar"), (0, "Solo_Bass"), (1, "Solo_Guitar")])
        # `-503` keeps every Rivals read frozen, `/rivals/all` included (no fallback).
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base + "/api/player/fixture-riv-503/rivals/all")
        self.assertEqual(error.exception.code, 503)
        # The retry state holds still through the journey's checks on the slow runner, and a
        # tap's backed-off countdown (the 300 s cap) reads above the first one (#699).
        self.assertEqual(error.exception.headers["Retry-After"], str(RIVALS_FREEZE_RETRY_AFTER))
        self.assertGreater(RIVALS_FREEZE_RETRY_AFTER * 2, 300)

    def test_service_info_discovery_fixture_reports_attempt_progress(self):
        """The opt-in discovery body carries the web's schema-1 attempt counts."""
        server = FixtureServer(("127.0.0.1", 0), FixtureHandler, service_info_discovery=True)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            with urlopen(f"http://127.0.0.1:{server.server_port}/api/service-info") as response:
                current = json.load(response)["currentUpdate"]
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=2)
        self.assertEqual(current["status"], "updating")
        self.assertEqual(current["phaseId"], "post.registered_player_band_discovery")
        self.assertEqual(current["attemptProgress"], {
            "schemaVersion": 1, "attemptedThisPass": 1310, "retryableUnavailableThisPass": 70,
        })

    def test_ranking_and_band_accuracy_use_the_live_ten_thousandths_scale(self):
        """Accuracy fields match production (`1000000` = 100%), never a 0–1 fraction or per-mille."""
        rows = [
            _ranking_entry(1, "fixture-player-1", "Player"),
            _band_ranking_entry(1), _band_detail("fixture-team-1", 1, "Band_Duets"),
        ]
        values = [row["avgAccuracy"] for row in rows]
        song_row = _song_band_leaderboard_entry(1, "Band_Duets")
        values += [song_row["accuracy"], *(m["accuracy"] for m in song_row["members"])]
        for value in values:
            with self.subTest(value=value):
                self.assertGreaterEqual(value, 500_000)
                self.assertLessEqual(value, 1_000_000)

    def test_song_band_previews_read_every_size_and_append_the_selected_band(self):
        """`/bands/all` is not swallowed by the per-size route and echoes `accountId`."""
        with urlopen(self.base + "/api/leaderboard/fixture-pulse/bands/all?top=10") as response:
            body = json.load(response)
        self.assertEqual(body["songId"], "fixture-pulse")
        self.assertEqual([band["bandType"] for band in body["bands"]],
                         ["Band_Duets", "Band_Trios", "Band_Quad"])
        self.assertEqual(body["bands"][0]["count"], 2)
        self.assertIsNone(body["bands"][0]["selectedPlayerEntry"])
        self.assertEqual(body["bands"][1]["entries"], [])
        with urlopen(self.base + "/api/leaderboard/fixture-pulse/bands/all?top=10"
                     "&accountId=fixture-player-1") as response:
            selected = json.load(response)["bands"][0]["selectedPlayerEntry"]
        self.assertEqual(selected["rank"], 29)
        self.assertEqual(selected["members"][0]["accountId"], "fixture-player-1")
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base + "/api/leaderboard/fixture-pulse/bands/all?top=51")
        self.assertEqual(error.exception.code, 400)

    def test_song_band_board_holds_the_appended_band_at_its_rank(self):
        """The full Duos board lists the rank-29 band Song Detail appends on page 2 and
        returns it as `selectedPlayerEntry` for the pinned footer (issue #307)."""
        board = "/api/leaderboard/fixture-pulse/bands/Band_Duets?top=25"
        with urlopen(self.base + board + "&offset=0") as response:
            first = json.load(response)
        self.assertEqual(first["totalEntries"], 29)
        self.assertEqual([e["rank"] for e in first["entries"]], list(range(1, 26)))
        self.assertIsNone(first["selectedPlayerEntry"])
        with urlopen(self.base + board + "&offset=25&accountId=fixture-player-1") as response:
            second = json.load(response)
        self.assertEqual([e["rank"] for e in second["entries"]], [26, 27, 28, 29])
        self.assertEqual(second["entries"][-1]["bandId"], "fixture-band-fixture-player-1")
        self.assertEqual(second["selectedPlayerEntry"], second["entries"][-1])
        self.assertIsNone(second["selectedBandEntry"])
        with urlopen(self.base + "/api/leaderboard/fixture-pulse/bands/all?top=10"
                     "&accountId=fixture-player-1") as response:
            duets = json.load(response)["bands"][0]
        self.assertEqual(duets["selectedPlayerEntry"], second["entries"][-1])
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base + board + "&offset=0&accountId=a&accountId=b")
        self.assertEqual(error.exception.code, 400)

    def test_song_band_page_returns_the_selected_players_band_for_the_footer(self):
        """`/bands/{bandType}?accountId=` adds the player's band; no player or no rows adds none."""
        path = "/api/leaderboard/fixture-pulse/bands/Band_Duets?top=25&offset=0"
        with urlopen(self.base + path) as response:
            self.assertIsNone(json.load(response)["selectedPlayerEntry"])
        with urlopen(self.base + path + "&accountId=fixture-player-1") as response:
            body = json.load(response)
        selected = body["selectedPlayerEntry"]
        self.assertEqual((selected["rank"], selected["bandType"]), (29, "Band_Duets"))
        self.assertEqual(selected["members"][0]["accountId"], "fixture-player-1")
        self.assertEqual(body["totalEntries"], 29)
        with urlopen(self.base + "/api/leaderboard/fixture-pulse/bands/Band_Trios?top=25&offset=0"
                     "&accountId=fixture-player-1") as response:
            self.assertIsNone(json.load(response)["selectedPlayerEntry"])
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base + path + "&accountId=fixture-player-1&accountId=fixture-player-2")
        self.assertEqual(error.exception.code, 400)

    def test_band_song_rows_index_one_team_and_503_while_unpublished(self):
        """Songs' band score index (#340): one row per scored song, echoing team and combo."""
        scored = "fixture-player-1:fixture-player-2"
        with urlopen(self.base + f"/api/rankings/bands/Band_Duets/{scored}/song-rows") as response:
            body = json.load(response)
        self.assertEqual((body["bandType"], body["teamKey"], body["comboId"]),
                         ("Band_Duets", scored, None))
        self.assertEqual(body["count"], len(body["entries"]))
        self.assertEqual([e["songId"] for e in body["entries"]], ["fixture-pulse"])
        with urlopen(self.base + "/api/rankings/bands/Band_Duets/fixture-player-1:fixture-band-empty/song-rows") as response:
            self.assertEqual(json.load(response)["entries"], [])
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base + "/api/rankings/bands/Band_Duets/fixture-player-1:fixture-band-unavailable/song-rows")
        self.assertEqual(error.exception.code, 503)

    def test_band_index_hold_releases_only_the_empty_team(self):
        """A held empty index settles on release without blocking a scored team."""
        control = self.base + "/__fixture__/hold-band-index?phase="
        index = self.base + "/api/rankings/bands/Band_Duets/fixture-player-1:"
        entered = threading.Event()
        wait_for_empty_band = self.server.wait_for_empty_band

        def wait():
            entered.set()
            return wait_for_empty_band()

        def read(url):
            with urlopen(url, timeout=5) as response:
                return json.load(response)

        with patch.object(self.server, "wait_for_empty_band", side_effect=wait), ThreadPoolExecutor() as pool:
            self.assertEqual(read(control + "hold"), {"phase": "hold"})
            pending = pool.submit(read, index + "fixture-band-empty/song-rows")
            try:
                self.assertTrue(entered.wait(timeout=5))
                scored = read(index + "fixture-player-2/song-rows")
                self.assertEqual([entry["songId"] for entry in scored["entries"]], ["fixture-pulse"])
                self.assertTrue(pending.running(), "The empty read must still be held")
            finally:
                self.assertEqual(read(control + "release"), {"phase": "release"})
            self.assertEqual(pending.result()["entries"], [])

    def test_full_rankings_holds_only_the_addressed_full_page(self):
        """Next cannot hold a preview or the first page of a different instrument."""
        next_request = "/api/rankings/Solo_Guitar?page=2&pageSize=25"
        control = "/__fixture__/hold-full-rankings?target=next&phase="
        ready = self.server.full_rankings_ready[("Solo_Guitar", 2, 25)]
        entered = threading.Event()
        wait_for_release = ready.wait

        def wait(timeout=None):
            entered.set()
            return wait_for_release(timeout)

        def read(path):
            with urlopen(self.base + path, timeout=5) as response:
                return json.load(response)

        with patch.object(ready, "wait", side_effect=wait), ThreadPoolExecutor() as pool:
            self.assertEqual(read(control + "hold"), {"phase": "hold"})
            pending = pool.submit(read, next_request)
            try:
                self.assertTrue(entered.wait(timeout=5))
                self.assertEqual(read("/api/rankings/Solo_Guitar?page=2&pageSize=10")["pageSize"], 10)
                self.assertEqual(read("/api/rankings/Solo_Drums?page=1&pageSize=25")["instrument"], "Solo_Drums")
                self.assertFalse(pending.done())
            finally:
                self.assertEqual(read(control + "release"), {"phase": "release"})
            self.assertEqual(pending.result()["page"], 2)

    def test_rivals_retry_hold_parks_only_the_failed_lead_scope(self):
        """Retry parks one synthetic 503 and counts only the failure fixture's reads."""
        control = "/__fixture__/hold-song-rivals?target=retry&phase="
        ready = self.server.song_rivals_ready["fixture-riv-503"]
        entered = threading.Event()
        wait_for_release = ready.wait

        def wait(timeout=None):
            entered.set()
            return wait_for_release(timeout)

        def read(path):
            with urlopen(self.base + path, timeout=5) as response:
                return json.load(response)

        with patch.object(ready, "wait", side_effect=wait), ThreadPoolExecutor() as pool:
            self.assertEqual(read(control + "hold"), {"phase": "hold"})
            pending = pool.submit(read, "/api/player/fixture-riv-503/rivals/Solo_Guitar")
            try:
                self.assertTrue(entered.wait(timeout=5))
                self.assertEqual(read("/api/player/fixture-riv/rivals/Solo_Guitar")["combo"], "Solo_Guitar")
                for path in ("rivals/Solo_Bass", "leaderboard-rivals/Solo_Guitar"):
                    with self.assertRaises(HTTPError) as error:
                        read("/api/player/fixture-riv-503/" + path)
                    self.assertEqual(error.exception.code, 503)
                self.assertFalse(pending.done())
                self.assertEqual(read("/__fixture__/rivals-retry-reads"), {
                    "song:Solo_Guitar": 1, "song:Solo_Bass": 1, "leaderboard:Solo_Guitar:totalscore": 1,
                })
            finally:
                self.assertEqual(read(control + "release"), {"phase": "release"})
            with self.assertRaises(HTTPError) as error:
                pending.result()
            self.assertEqual(error.exception.code, 503)

    def test_outside_viewer_ranks_outside_every_top_five(self):
        """`fixture-riv-ranked` (#370, #493) reads 45th of 60 on instrument and combo boards, never on them."""
        with urlopen(self.base + "/api/rankings/Solo_Guitar/fixture-riv-ranked") as response:
            row = json.load(response)
        self.assertEqual((row["accountId"], row["totalScoreRank"], row["totalRankedAccounts"], row["songsPlayed"]),
                         ("fixture-riv-ranked", 45, 60, 30))
        with urlopen(self.base + "/api/rankings/combo/fixture-riv-ranked?combo=03&rankBy=totalscore") as response:
            combo = json.load(response)
        self.assertEqual((combo["comboId"], combo["rank"], combo["totalAccounts"]), ("03", 45, 60))
        with urlopen(self.base + "/api/rankings/Solo_Guitar?page=1&pageSize=10") as response:
            self.assertNotIn("fixture-riv-ranked", [e["accountId"] for e in json.load(response)["entries"]])
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base + "/api/rankings/Solo_Guitar/fixture-riv")
        self.assertEqual(error.exception.code, 404)

    def test_combo_rankings_serve_board_and_player_and_reject_cross_group(self):
        """Combo boards (#602) page the roster, rank one player, 400 single charts and 404 cross-group or unranked reads."""
        with urlopen(self.base + "/api/rankings/combo?combo=0F&rankBy=totalscore&page=1&pageSize=10") as response:
            board = json.load(response)
        self.assertEqual((board["comboId"], board["totalAccounts"]), ("0f", 3))
        self.assertEqual([e["rank"] for e in board["entries"]], [1, 2, 3])
        with urlopen(self.base + "/api/rankings/combo/fixture-player-2?combo=30&rankBy=fcrate") as response:
            player = json.load(response)
        self.assertEqual((player["comboId"], player["rank"], player["rankBy"]), ("30", 2, "fcrate"))
        for path, code in (("/api/rankings/combo?combo=11", 404), ("/api/rankings/combo?combo=01", 400),
                           ("/api/rankings/combo/fixture-player-404?combo=0f", 404)):
            with self.subTest(route=path), self.assertRaises(HTTPError) as error:
                urlopen(self.base + path)
            self.assertEqual(error.exception.code, code)
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base + "/api/rankings/combo/fixture-rank-fail?combo=0f")
        self.assertEqual(error.exception.code, 500)

    def test_large_rankings_mode_pages_deep_and_keeps_default_small(self):
        """`--large-rankings` pads rows for pagers; the default roster stays three accounts."""
        with urlopen(self.base + "/api/rankings/Solo_Guitar?page=1&pageSize=25") as response:
            self.assertEqual(json.load(response)["totalAccounts"], 3)
        large = FixtureServer(("127.0.0.1", 0), FixtureHandler, large_rankings=True)
        thread = threading.Thread(target=large.serve_forever, daemon=True)
        thread.start()
        base = f"http://127.0.0.1:{large.server_port}"
        try:
            with urlopen(base + "/api/rankings/Solo_Guitar?page=48&pageSize=25") as response:
                body = json.load(response)
            self.assertEqual(body["totalAccounts"], 1_200)
            self.assertEqual(len(body["entries"]), 25)
            self.assertEqual(body["entries"][-1]["accountId"], "fixture-rank-1200")
            self.assertTrue(all(e["totalScore"] > 0 and e["adjustedSkillRating"] > 0 for e in body["entries"]))
            with urlopen(base + "/api/rankings/Solo_Guitar/fixture-rank-600") as response:
                self.assertEqual(json.load(response)["totalScoreRank"], 600)
            with urlopen(base + "/api/rankings/bands/Band_Duets?page=24&pageSize=25") as response:
                bands = json.load(response)
            self.assertEqual(bands["totalTeams"], 600)
            self.assertEqual(len(bands["entries"]), 25)
            with urlopen(base + "/api/leaderboard/fixture-pulse/bands/Band_Duets?top=25&offset=50"
                         "&accountId=fixture-player-1") as response:
                song_bands = json.load(response)
            self.assertEqual(song_bands["totalEntries"], 75)
            self.assertEqual(song_bands["entries"][-1]["rank"], 75)
            self.assertTrue(all(e["score"] > 0 for e in song_bands["entries"]))
            self.assertIsNotNone(song_bands["selectedPlayerEntry"])
        finally:
            large.shutdown()
            large.server_close()
            thread.join(timeout=2)

    def test_large_catalogue_mode_adds_every_section_and_serves_their_charts(self):
        """`--large-catalogue` appends synthetic songs across #, A–Z; default stays two songs."""
        with urlopen(self.base + "/api/songs") as response:
            self.assertEqual(json.load(response)["count"], 2)
        large = FixtureServer(("127.0.0.1", 0), FixtureHandler, large_catalogue=True)
        thread = threading.Thread(target=large.serve_forever, daemon=True)
        thread.start()
        base = f"http://127.0.0.1:{large.server_port}"
        try:
            with urlopen(base + "/api/songs") as response:
                body = json.load(response)
            self.assertEqual(body["count"], len(body["songs"]))
            self.assertGreaterEqual(body["count"], 100)
            initials = {song["title"][0] for song in body["songs"]}
            self.assertTrue(set("ABCDEFGHIJKLMNOPQRSTUVWXYZ") <= {c.upper() for c in initials})
            self.assertTrue(any(c.isdigit() for c in initials))
            self.assertEqual(len({song["songId"] for song in body["songs"]}), body["count"])
            with urlopen(base + "/api/leaderboard/fixture-song-5/Solo_Guitar?top=10") as response:
                self.assertEqual(len(json.load(response)["entries"]), 10)
        finally:
            large.shutdown()
            large.server_close()
            thread.join(timeout=2)

    def test_long_titles_mode_retitles_only_the_scrollable_song(self):
        """`--long-titles` widens `fixture-pulse`'s title; its boards still scroll."""
        with urlopen(self.base + "/api/songs") as response:
            default = json.load(response)
        server = FixtureServer(("127.0.0.1", 0), FixtureHandler, long_titles=True)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = f"http://127.0.0.1:{server.server_port}"
        try:
            with urlopen(base + "/api/songs") as response:
                etag = response.headers["ETag"]
                body = json.load(response)
            self.assertNotEqual(etag, '"fst-fixture-songs-v1"')
            titles = {song["songId"]: song["title"] for song in body["songs"]}
            self.assertGreaterEqual(len(titles["fixture-pulse"]), 90)
            for song in default["songs"]:
                if song["songId"] != "fixture-pulse":
                    self.assertEqual(titles[song["songId"]], song["title"])
            with urlopen(base + "/api/leaderboard/fixture-pulse/Solo_Guitar?top=25") as response:
                self.assertGreaterEqual(len(json.load(response)["entries"]), 20)
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=2)

    def test_long_row_text_mode_widens_catalogue_rankings_search_and_rivals(self):
        """`--long-row-text` supplies synthetic overflow for native row captures."""
        server = FixtureServer(("127.0.0.1", 0), FixtureHandler, long_row_text=True)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = f"http://127.0.0.1:{server.server_port}"
        try:
            with urlopen(base + "/api/songs") as response:
                catalogue = json.load(response)
            pulse = next(song for song in catalogue["songs"] if song["songId"] == "fixture-pulse")
            self.assertGreater(len(pulse["title"]), 80)

            with urlopen(base + "/api/rankings/Solo_Guitar?page=1&pageSize=3") as response:
                rankings = json.load(response)
            self.assertGreater(len(rankings["entries"][0]["displayName"]), 80)

            with urlopen(base + "/api/account/search?q=Fixture&limit=2") as response:
                players = json.load(response)
            self.assertGreater(len(players["results"][0]["displayName"]), 80)

            with urlopen(base + "/api/player/fixture-player-1/rivals/all") as response:
                rivals = json.load(response)
            self.assertGreater(len(rivals["above"][0]["displayName"]), 80)
            self.assertGreater(len(rivals["below"][0]["displayName"]), 80)
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=2)

    def test_dense_song_detail_has_realistic_previews_and_matching_boards(self):
        """Exercise all 120 preview rows, their drill-downs, and the unchanged sparse control."""
        from tools.mock_service import INSTRUMENTS

        def read(base, path):
            with urlopen(base + path) as response:
                return json.load(response)

        chart = "/api/leaderboard/fixture-pulse/"
        self.assertEqual(read(self.base, chart + "Solo_Bass?top=10")["count"], 0)
        with FixtureServer(("127.0.0.1", 0), FixtureHandler, dense_song_detail=True) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            base = f"http://127.0.0.1:{server.server_port}"
            try:
                songs = read(base, "/api/songs")["songs"]
                pulse = next(song for song in songs if song["songId"] == "fixture-pulse")
                self.assertEqual(len([v for v in pulse["difficulty"].values() if v != 99 and v is not None]), 9)
                for instrument in INSTRUMENTS:
                    preview = read(base, chart + instrument + "?top=10")
                    board = read(base, chart + instrument + "?top=25")
                    self.assertEqual((preview["count"], board["count"]), (10, 25))
                    self.assertEqual(preview["entries"], board["entries"][:10])
                bands = read(base, chart + "bands/all?top=10")["bands"]
                self.assertEqual([b["bandType"] for b in bands], ["Band_Duets", "Band_Trios", "Band_Quad"])
                for size, band in enumerate(bands, 2):
                    board = read(base, chart + "bands/" + band["bandType"] + "?top=25")
                    self.assertEqual((band["count"], board["count"]), (10, 25))
                    self.assertEqual(band["entries"], board["entries"][:10])
                    self.assertTrue(all(len(e["members"]) == size for e in band["entries"]))
                    self.assertGreater(len({tuple(m["instruments"]) for e in band["entries"] for m in e["members"]}), 1)
            finally:
                server.shutdown()
                worker.join(timeout=2)

    def test_song_leaderboard_paging_mode_slows_later_pages_and_fails_the_last(self):
        """`--song-leaderboard-paging`: four Lead pages, later ones slow, page 4 fails (#316)."""
        from tools import mock_service
        with urlopen(self.base + "/api/leaderboard/fixture-pulse/Solo_Guitar?top=25") as response:
            self.assertEqual(json.load(response)["totalEntries"], 26)
        paging = FixtureServer(("127.0.0.1", 0), FixtureHandler, song_leaderboard_paging=True)
        thread = threading.Thread(target=paging.serve_forever, daemon=True)
        thread.start()
        base = f"http://127.0.0.1:{paging.server_port}/api/leaderboard/fixture-pulse/Solo_Guitar"
        try:
            with patch.object(mock_service.time, "sleep") as sleep:
                with urlopen(base + "?top=25") as response:
                    first = json.load(response)
                sleep.assert_not_called()
                self.assertEqual(first["totalEntries"], 100)
                self.assertEqual(len(first["entries"]), 25)
                with urlopen(base + "?top=25&offset=50") as response:
                    third = json.load(response)
                self.assertEqual([e["rank"] for e in third["entries"]][:1], [51])
                sleep.assert_called_with(mock_service.SLOW_SONG_LEADERBOARD_PAGE_SECONDS)
                with self.assertRaises(HTTPError) as failure:
                    urlopen(base + "?top=25&offset=75")
                self.assertEqual(failure.exception.code, 500)
            with urlopen(f"http://127.0.0.1:{paging.server_port}"
                         "/api/leaderboard/fixture-pulse/Solo_Bass?top=25") as response:
                self.assertEqual(json.load(response)["totalEntries"], 0)
        finally:
            paging.shutdown()
            paging.server_close()
            thread.join(timeout=2)

    def test_song_leaderboard_jump_mode_returns_the_selected_score_on_delayed_page_four(self):
        """The selected profile and successful page 4 agree; page 1 needs a wider score column."""
        from tools import mock_service
        with FixtureServer(("127.0.0.1", 0), FixtureHandler, song_leaderboard_jump=True) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            base = f"http://127.0.0.1:{server.server_port}"
            board = base + "/api/leaderboard/fixture-pulse/Solo_Guitar?top=25"
            try:
                with urlopen(base + "/api/player/fixture-page-jump") as response:
                    player = json.load(response)
                with patch.object(mock_service.time, "sleep") as sleep:
                    with urlopen(board) as response:
                        first = json.load(response)
                    sleep.assert_not_called()
                    with urlopen(board + "&offset=75") as response:
                        last = json.load(response)
                    sleep.assert_called_once_with(mock_service.SONG_LEADERBOARD_JUMP_PAGE_SECONDS)
                self.assertEqual(first["totalEntries"], 100)
                self.assertEqual(len(last["entries"]), 25)
                self.assertGreater(max(e["score"] for e in first["entries"]), 99_999)
                self.assertLess(max(e["score"] for e in last["entries"]), 100_000)
                self.assertNotIn(player["accountId"], {e["accountId"] for e in first["entries"]})
                selected, = [e for e in last["entries"] if e["accountId"] == player["accountId"]]
                profile_score, = player["scores"]
                self.assertEqual(selected["displayName"], player["displayName"])
                self.assertEqual((selected["rank"], selected["score"], selected["season"]),
                                 (profile_score["rk"], profile_score["sc"], profile_score["sn"]))
            finally:
                server.shutdown()
                thread.join(timeout=2)

    def test_multi_instrument_song_history_feeds_instrument_switching(self):
        """`fixture-history-multi` has Lead (pages), Bass (one page) and gold Drums rows."""
        with urlopen(self.base + "/api/player/fixture-history-multi/history?songId=fixture-pulse") as response:
            body = json.load(response)
        counts = {}
        for row in body["history"]:
            counts[row["instrument"]] = counts.get(row["instrument"], 0) + 1
            self.assertEqual(row["songId"], "fixture-pulse")
            self.assertLessEqual(row["accuracy"], 1000000)
        self.assertEqual(counts, {"Solo_Guitar": 8, "Solo_Bass": 2, "Solo_Drums": 3})
        self.assertEqual(body["count"], 13)
        self.assertTrue(any(row["isFullCombo"] and row["accuracy"] == 1000000 for row in body["history"]))

    def test_combo_rankings_follow_the_live_wire_shape(self):
        """Combo boards and the own-row read answer within-group combos only (issue #602)."""
        with urlopen(self.base + "/api/rankings/combo?combo=03&rankBy=totalscore&page=1&pageSize=5") as response:
            board = json.load(response)
        self.assertEqual(board["comboId"], "03")
        self.assertEqual(board["totalAccounts"], 3)
        self.assertEqual([row["rank"] for row in board["entries"]], [1, 2, 3])
        self.assertEqual(set(board["entries"][0]), {
            "rank", "accountId", "displayName", "adjustedRating", "weightedRating", "fcRate",
            "totalScore", "maxScorePercent", "songsPlayed", "totalChartedSongs",
            "fullComboCount", "computedAt",
        })
        with urlopen(self.base + "/api/rankings/combo/fixture-rank-3?combo=03&rankBy=totalscore") as response:
            own = json.load(response)
        self.assertEqual((own["rank"], own["comboId"], own["totalAccounts"]), (3, "03", 3))
        for bad, code in (
            ("/api/rankings/combo?combo=01", 400),
            ("/api/rankings/combo?combo=11", 404),
            ("/api/rankings/combo/fixture-nobody?combo=03", 404),
        ):
            with self.subTest(route=bad), self.assertRaises(HTTPError) as failure:
                urlopen(self.base + bad)
            self.assertEqual(failure.exception.code, code)

    def test_player_rank_history_is_a_bounded_pure_read(self):
        """Demo players get the committed 7-day series; others are unranked, not 404."""
        route = "/api/rankings/Solo_Guitar/fixture-player-1/history?days=30"
        with urlopen(self.base + route) as response:
            body = json.load(response)
        self.assertEqual(body["instrument"], "Solo_Guitar")
        self.assertEqual(body["accountId"], "fixture-player-1")
        self.assertEqual(len(body["history"]), 7)
        with urlopen(self.base + "/api/rankings/Solo_Bass/fixture-empty/history") as response:
            self.assertEqual(json.load(response)["history"], [])
        for bad in (
            "/api/rankings/Nope/fixture-player-1/history",
            "/api/rankings/Solo_Guitar/fixture-player-1/history?unexpected=1",
        ):
            with self.subTest(route=bad), self.assertRaises(HTTPError) as failure:
                urlopen(self.base + bad)
            self.assertIn(failure.exception.code, {400, 404})

    def test_notify_many_feed_scrolls_newest_first_and_honours_limit(self):
        """The #469 account's feed is long, unique, newest first and capped by limit."""
        route = "/api/player/fixture-notify-many/notifications"
        with urlopen(self.base + route + "?limit=50") as response:
            items = json.load(response)["items"]
        self.assertEqual(len(items), 24)
        self.assertEqual(len({item["notificationGuid"] for item in items}), 24)
        self.assertEqual(items[0]["notificationGuid"], "fixture-notify-many-0")
        detected = [item["detectedAt"] for item in items]
        self.assertEqual(detected, sorted(detected, reverse=True))
        with urlopen(self.base + route + "?limit=5") as response:
            self.assertEqual(len(json.load(response)["items"]), 5)
        with urlopen(self.base + "/api/player/fixture-player-1/notifications?limit=50") as response:
            self.assertEqual(len(json.load(response)["items"]), 2)

    def test_notify_empty_feeds_distinguish_a_completed_detection_run(self):
        """Only the account with a completed detection run reports generated."""
        for account, generated in (
            ("fixture-notify-empty-generated", True), ("fixture-empty", False),
        ):
            with self.subTest(account=account), \
                 urlopen(self.base + f"/api/player/{account}/notifications") as response:
                body = json.load(response)
                self.assertEqual(body["items"], [])
                self.assertIs(body["notificationsGenerated"], generated)
                self.assertEqual(body["sourceRunId"], 1 if generated else None)

    def test_notification_retry_control_releases_held_failure_and_recovers(self):
        """A new read recovers only after the control releases its failure."""
        control = self.base + "/__fixture__/notification-retry?phase="
        feed = self.base + "/api/player/fixture-notify-retry/notifications"
        with self.assertRaises(HTTPError) as invalid:
            urlopen(control + "unexpected", timeout=2)
        self.assertEqual(invalid.exception.code, 400)
        with urlopen(control + "hold", timeout=2):
            pass
        entered = threading.Event()
        original_wait = self.server.notification_recovers

        def wait_for_release():
            entered.set()
            return original_wait()

        codes = []

        def read_feed():
            try:
                with urlopen(feed, timeout=3) as response:
                    codes.append(response.status)
            except HTTPError as error:
                codes.append(error.code)

        with patch.object(self.server, "notification_recovers", wait_for_release):
            thread = threading.Thread(target=read_feed, daemon=True)
            thread.start()
            self.assertTrue(entered.wait(timeout=2))
            self.assertTrue(thread.is_alive())
            with urlopen(self.base + "/api/player/fixture-empty/notifications", timeout=2) as response:
                self.assertEqual(json.load(response)["items"], [])
            with urlopen(control + "fail", timeout=2):
                pass
            thread.join(timeout=3)
        self.assertEqual(codes, [500])
        with urlopen(control + "recover", timeout=2):
            pass
        with urlopen(feed, timeout=2) as response:
            self.assertEqual(json.load(response)["items"][0]["notificationGuid"], "fixture-notify-retry-1")

    def test_paged_leaderboard_and_original_artwork(self):
        """One page of 25 and one page of one share a 26-entry total."""
        with urlopen(self.base + "/api/leaderboard/fixture-pulse/Solo_Guitar?top=25&offset=0") as response:
            first = json.load(response)
        self.assertEqual(first["count"], 25)
        self.assertEqual(first["localEntries"], 26)
        self.assertEqual(first["entries"][0]["accuracy"], 979_999)
        self.assertFalse(first["entries"][0]["isFullCombo"])
        self.assertNotIn("accuracy", first["entries"][2])
        self.assertFalse(first["entries"][2]["isFullCombo"])
        self.assertNotIn("accuracy", first["entries"][3])
        self.assertTrue(first["entries"][3]["isFullCombo"])
        self.assertEqual(first["entries"][25 - 1]["rank"], 25)
        with urlopen(self.base + "/api/leaderboard/fixture-pulse/Solo_Guitar?top=25&offset=25") as response:
            second = json.load(response)
        self.assertEqual(second["count"], 1)
        self.assertEqual(second["entries"][0]["rank"], 26)
        with urlopen(self.base + "/__fixture__/last-score-query") as response:
            self.assertEqual(json.load(response)["last"], {
                "top": 25, "offset": 25, "leeway": None,
            })
        with urlopen(
            self.base + "/api/leaderboard/fixture-pulse/Solo_Guitar?leeway=1.5"
        ):
            pass
        with urlopen(self.base + "/__fixture__/last-score-query") as response:
            self.assertEqual(json.load(response)["last"]["leeway"], 1.5)
        with urlopen(
            self.base + "/api/leaderboard/fixture-pulse/Solo_Guitar?top=10&offset=0"
        ):
            pass
        with urlopen(self.base + "/__fixture__/last-score-query") as response:
            self.assertEqual(json.load(response)["last"]["top"], 10)
        with urlopen(self.base + "/__fixture__/last-full-score-query") as response:
            self.assertEqual(json.load(response)["last"], {
                "top": 25, "offset": 0, "leeway": 1.5,
            })
        with urlopen(self.base + "/__fixture__/art/pulse.png") as response:
            self.assertEqual(response.headers["Content-Type"], "image/png")
            self.assertEqual(response.read()[:8], b"\x89PNG\r\n\x1a\n")
        self.assertNotEqual(fixture_artwork("pulse"), fixture_artwork("orbit"))
        asset = ROOT / "apple/Tests/FestivalUITests/Fixtures/pulse.png"
        self.assertEqual(asset.read_bytes(), fixture_artwork("pulse"))

    def test_account_search_hold_only_waits_for_the_synthetic_query(self):
        """A journey can observe pending work and release it without blocking other searches."""
        control = self.base + "/__fixture__/hold-account-search"
        request = self.base + "/api/account/search?q=held%20player%20search&limit=10"

        def read(url):
            with urlopen(url, timeout=5) as response:
                return json.load(response)

        streaming = threading.Event()

        def held_read():
            with urlopen(request, timeout=5) as response:
                first = response.read(1)
                streaming.set()
                return json.loads(first + response.read())

        self.assertEqual(read(control + "?phase=hold"), {"held": True, "waiting": 0})
        with patch("tools.mock_service.ACCOUNT_SEARCH_KEEPALIVE_SECONDS", 0.05), \
                ThreadPoolExecutor(max_workers=1) as pool:
            held = pool.submit(held_read)
            try:
                self.assertTrue(streaming.wait(2), "The held read must send a heartbeat before release")
                self.assertEqual(read(control), {"held": True, "waiting": 1})
                other = read(self.base + "/api/account/search?q=Fixture&limit=1")
                self.assertEqual(other["results"][0]["accountId"], "fixture-player-1")
                self.assertFalse(held.done())
            finally:
                read(control + "?phase=release")
            self.assertEqual(held.result(timeout=2), {"results": []})
        self.assertEqual(read(control), {"held": False, "waiting": 0})

        read(control + "?phase=hold")
        try:
            with patch("tools.mock_service.ACCOUNT_SEARCH_HOLD_SECONDS", 0), self.assertRaises(IncompleteRead):
                read(request)
            self.assertEqual(read(control), {"held": True, "waiting": 0})
        finally:
            read(control + "?phase=release")

    def test_account_search_is_bounded_and_does_not_accept_selected_headers(self):
        """Player search returns only synthetic names and distinguishes a 403 from empty."""
        with urlopen(self.base + "/api/account/search?q=Fixture%20Player&limit=10") as response:
            players = json.load(response)["results"]
        self.assertEqual([player["accountId"] for player in players], [
            "fixture-player-1", "fixture-player-2",
        ])
        with urlopen(self.base + "/api/account/search?q=Fixture&limit=1") as response:
            self.assertEqual(len(json.load(response)["results"]), 1)
        with urlopen(self.base + "/api/account/search?q=missing&limit=10") as response:
            self.assertEqual(json.load(response), {"results": []})
        with urlopen(self.base + "/api/account/search?q=ab&limit=10") as response:
            players = json.load(response)["results"]
        self.assertEqual(len(players), 10)
        self.assertTrue(all(player["accountId"].startswith("fixture-rival-scroll-")
                            for player in players))
        self.assertTrue(all(len(player["displayName"]) > 80 for player in players))
        with urlopen(self.base + "/api/account/search?q=C%2B%2B&limit=10") as response:
            self.assertEqual(
                [player["accountId"] for player in json.load(response)["results"]],
                ["fixture-cpp"],
            )
        with self.assertRaises(HTTPError) as lost_plus:
            urlopen(self.base + "/api/account/search?q=C++&limit=10")
        self.assertEqual(lost_plus.exception.code, 400)
        with urlopen(self.base + "/api/account/search?q=Fi&limit=10") as response:
            self.assertEqual(len(json.load(response)["results"]), 2)
        with urlopen(self.base + "/api/account/search?q=Pl&limit=10") as response:
            self.assertEqual(json.load(response), {"results": []})
        with patch("tools.mock_service.SLOW_ACCOUNT_SEARCH_SECONDS", 0), \
                urlopen(self.base + "/api/account/search?q=slowpoke&limit=10") as response:
            self.assertEqual(json.load(response), {"results": []})
        for route, expected in (
            ("/api/account/search?q=blocked&limit=10", 403),
            ("/api/account/search?q=busy&limit=10", 503),
            ("/api/account/search?q=rate&limit=10", 429),
            ("/api/account/search?q=Fi&limit=0", 400),
            ("/api/account/search?q=Fi&limit=11", 400),
            ("/api/account/search?q=Fi&limit=x", 400),
            ("/api/account/search?q=F&limit=10", 400),
            ("/api/account/search?q=Fi&q=other&limit=10", 400),
            ("/api/bands/search?q=fixture", 400),
            ("/api/bands/search?q=fixture&page=2&pageSize=10", 400),
            ("/api/bands/search?q=f&page=1&pageSize=10", 400),
            ("/api/bands/search?q=fixture&page=1&pageSize=0", 400),
            ("/api/bands/search?q=busy&page=1&pageSize=10", 503),
        ):
            with self.subTest(route=route), self.assertRaises(HTTPError) as failure:
                urlopen(self.base + route)
            self.assertEqual(failure.exception.code, expected)
        with urlopen(self.base + "/api/bands/search?q=Syncing&page=1&pageSize=10") as response:
            bands = json.load(response)
        self.assertEqual([band["teamKey"] for band in bands["results"]], ["fixture-team-2"])
        self.assertEqual(bands["results"][0]["members"][1]["displayName"], "Syncing Player")
        with urlopen(self.base + "/api/bands/search?q=Fixture&page=1&pageSize=1") as response:
            self.assertEqual(len(json.load(response)["results"]), 1)
        with urlopen(self.base + "/api/bands/search?q=zzz&page=1&pageSize=10") as response:
            self.assertEqual(json.load(response)["results"], [])
        for header in ("X-FST-Selected-Player", "X-FST-Selected-Band-Id", "X-API-Key"):
            with self.subTest(header=header), self.assertRaises(HTTPError) as failure:
                urlopen(Request(
                    self.base + "/api/account/search?q=Fixture&limit=10",
                    headers={header: "synthetic"},
                ))
            self.assertEqual(failure.exception.code, 400)

    def test_player_profiles_keep_available_syncing_empty_and_denied_distinct(self):
        """Two original accounts use compact score keys without mutation-shaped GETs."""
        with urlopen(Request(
            self.base + "/api/player/fixture-player-1",
            headers={"X-FST-Publication-Id": "7"},
        )) as response:
            first = json.load(response)
            self.assertEqual(response.headers["X-FST-Publication-Id"], "7")
        self.assertEqual(first["totalScores"], 2)
        self.assertEqual(first["scores"][0]["si"], "fixture-pulse")
        self.assertEqual(first["scores"][0]["ins"], "01")
        self.assertEqual(first["scores"][0]["acc"], 979)
        self.assertFalse(first["scores"][0]["fc"])
        self.assertTrue(all(row["ins"] == "01" for row in first["scores"]))
        with urlopen(self.base + "/api/player/fixture-player-2") as response:
            second = json.load(response)
        self.assertEqual(second["totalScores"], 3)
        self.assertTrue(second["scores"][0]["fc"])
        self.assertNotEqual(second["scores"][0]["sc"], first["scores"][0]["sc"])
        self.assertEqual(second["scores"][-1]["ins"], "04")
        self.assertGreater(second["scores"][-1]["sc"], 0)
        with urlopen(self.base + "/api/player/fixture-empty") as response:
            empty = json.load(response)
        self.assertEqual(empty["totalScores"], 0)
        self.assertEqual(empty["scores"], [])
        with urlopen(self.base + "/__fixture__/syncing-profile-reads") as response:
            self.assertEqual(json.load(response), {"reads": 0})
        with urlopen(self.base + "/api/player/fixture-syncing") as response:
            syncing = json.load(response)
            self.assertEqual(response.status, 202)
        self.assertEqual(syncing["status"], "syncing")
        self.assertTrue(syncing["notYetPublished"])
        self.assertEqual(syncing["scores"], [])
        for route, expected in (
            ("/api/player/fixture-denied", 403),
            ("/api/player/fixture-player-1?leeway=1", 400),
        ):
            with self.subTest(route=route), self.assertRaises(HTTPError) as error:
                urlopen(self.base + route)
            self.assertEqual(error.exception.code, expected)
        with urlopen(self.base + "/api/player/fixture-missing") as response:
            unknown = json.load(response)
        self.assertEqual(unknown["accountId"], "fixture-missing")
        self.assertEqual(unknown["scores"], [])
        self.assertIsNone(unknown["displayName"])
        with urlopen(self.base + "/__fixture__/syncing-profile-reads") as response:
            self.assertEqual(json.load(response), {"reads": 1})
        stale = Request(
            self.base + "/api/player/fixture-player-1",
            headers={"X-FST-Publication-Id": "6"},
        )
        with self.assertRaises(HTTPError) as error:
            urlopen(stale)
        self.assertEqual(error.exception.code, 409)
        selected = Request(
            self.base + "/api/player/fixture-player-1",
            headers={"X-FST-Selected-Player": "fixture-player-1"},
        )
        with self.assertRaises(HTTPError) as error:
            urlopen(selected)
        self.assertEqual(error.exception.code, 400)
        tracking = Request(
            self.base + "/api/player/fixture-player-1/track", data=b"{}", method="POST"
        )
        with self.assertRaises(HTTPError) as error:
            urlopen(tracking)
        self.assertEqual(error.exception.code, 405)

    def test_feedback_fixture_follows_the_service_contract(self):
        """The feedback fixture queues jobs, reports their status and refuses keys (issue #78)."""
        def post(title: str, headers: dict, fields=("kind", "platform", "description")) -> Request:
            values = {"kind": "bug", "platform": "ios", "description": "d", "title": title}
            parts = "".join(
                f"--B\r\nContent-Disposition: form-data; name=\"{name}\"\r\n\r\n{values[name]}\r\n"
                for name in (*fields, "title")
            )
            return Request(
                self.base + "/api/feedback", data=(parts + "--B--\r\n").encode(), method="POST",
                headers={"Content-Type": "multipart/form-data; boundary=B", **headers},
            )

        with urlopen(self.base + "/api/features") as response:
            self.assertTrue(json.load(response)["feedback"])
        with urlopen(post("[Bug] ok", {})) as response:
            self.assertEqual(response.status, 202)
            accepted = json.load(response)
        self.assertEqual(accepted["status"], "queued")
        self.assertRegex(accepted["id"], r"^[0-9a-f]{32}$")
        with urlopen(self.base + "/api/feedback/" + accepted["id"]) as response:
            status = json.load(response)
        self.assertEqual((status["status"], status["issueNumber"]), ("submitted", 1))

        with urlopen(post("[Bug] fixture-failed", {})) as response:
            failed_id = json.load(response)["id"]
        with urlopen(self.base + "/api/feedback/" + failed_id) as response:
            self.assertEqual(json.load(response)["status"], "failed")
        with self.assertRaises(HTTPError) as error:
            urlopen(self.base + "/api/feedback/" + "a" * 32)
        self.assertEqual(error.exception.code, 404)

        # #634: a slow job answers late and stays processing for a few reads, then files.
        started = time.monotonic()
        with urlopen(post("[Bug] fixture-slow", {})) as response:
            slow_id = json.load(response)["id"]
        self.assertGreaterEqual(time.monotonic() - started, FEEDBACK_SLOW_UPLOAD_S - 0.1)
        reads = []
        for _ in range(FEEDBACK_SLOW_READS + 1):
            with urlopen(self.base + "/api/feedback/" + slow_id) as response:
                reads.append(json.load(response)["status"])
        self.assertEqual(reads, ["processing"] * FEEDBACK_SLOW_READS + ["submitted"])

        for title, headers, fields, code, error_code in [
            ("[Bug] fixture-unavailable", {}, ("kind", "platform", "description"), 503, "feedback_busy"),
            ("[Bug] ok", {}, ("kind", "platform"), 400, "description_required"),
            ("[Bug] ok", {"X-API-Key": "x"}, ("kind", "platform", "description"), 400, "invalid_form"),
            ("[Bug] ok", {"X-FST-Selected-Player": "p"}, ("kind", "platform", "description"), 400, "invalid_form"),
        ]:
            with self.subTest(title=title, headers=headers):
                with self.assertRaises(HTTPError) as error:
                    urlopen(post(title, headers, fields))
                self.assertEqual(error.exception.code, code)
                self.assertEqual(json.load(error.exception)["code"], error_code)
                if code == 503:
                    self.assertEqual(error.exception.headers["Retry-After"], "60")

    def test_shared_player_rows_match_both_song_leaderboards(self):
        """Never prove selection with a profile that contradicts the chart fixture."""
        with urlopen(self.base + "/api/account/search?q=Fixture%20Player&limit=10") as response:
            discovered = {player["accountId"]: player for player in json.load(response)["results"]}
        for song in ("fixture-pulse", "fixture-orbit"):
            with urlopen(
                self.base + f"/api/leaderboard/{song}/Solo_Guitar?top=2&offset=0"
            ) as response:
                chart = json.load(response)
            for entry in chart["entries"]:
                with self.subTest(song=song, account=entry["accountId"]):
                    account_id = entry["accountId"]
                    with urlopen(self.base + f"/api/player/{account_id}") as response:
                        profile = json.load(response)
                    score = next(
                        row for row in profile["scores"]
                        if row["si"] == song and row["ins"] == "01"
                    )
                    self.assertEqual(discovered[account_id]["displayName"], entry["displayName"])
                    self.assertEqual(profile["displayName"], entry["displayName"])
                    self.assertEqual(score["sc"], entry["score"])
                    self.assertEqual(score["fc"], entry["isFullCombo"])
                    self.assertEqual(score["rk"], entry["rank"])
                    self.assertEqual(score["st"], entry["stars"])
                    self.assertEqual(score["sn"], entry["season"])
                    self.assertEqual(score["acc"], entry["accuracy"] // 1000)
                    self.assertAlmostEqual(score["pct"], entry["rank"] / chart["totalEntries"])

        with urlopen(
            self.base + "/api/leaderboard/fixture-pulse/Solo_Drums?top=25&offset=0"
        ) as response:
            drums = json.load(response)
        self.assertEqual(drums["count"], 1)
        self.assertEqual(drums["totalEntries"], 1)
        with urlopen(self.base + "/api/player/fixture-player-2") as response:
            second = json.load(response)
        drum = next(
            row for row in second["scores"]
            if row["si"] == "fixture-pulse" and row["ins"] == "04"
        )
        published = drums["entries"][0]
        self.assertEqual(published["accountId"], second["accountId"])
        self.assertEqual(published["displayName"], second["displayName"])
        for profile_field, chart_field in (
            ("sc", "score"), ("rk", "rank"), ("fc", "isFullCombo"),
            ("st", "stars"), ("sn", "season"),
        ):
            self.assertEqual(drum[profile_field], published[chart_field])
        self.assertEqual(drum["acc"], published["accuracy"] // 1_000)
        self.assertEqual(drum["te"], drums["totalEntries"])
        self.assertAlmostEqual(drum["pct"], drum["rk"] / drums["totalEntries"])
        for song in ("fixture-pulse", "fixture-orbit"):
            with urlopen(
                self.base + f"/api/leaderboard/{song}/Solo_Bass?top=25&offset=0"
            ) as response:
                bass = json.load(response)
            self.assertEqual(bass["count"], 0)
            self.assertEqual(bass["totalEntries"], 0)

    def test_isolated_metadata_edge_keeps_song_profile_shop_and_chart_coherent(self):
        """Long-title and seven-digit device proof never poisons the shared Bass fixture."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler, metadata_edge=True
        ) as edge:
            worker = threading.Thread(target=edge.serve_forever, daemon=True)
            worker.start()
            root = f"http://127.0.0.1:{edge.server_port}"
            try:
                with urlopen(root + "/__fixture__/health") as response:
                    health = json.load(response)
                self.assertTrue(health["options"]["metadataEdge"])
                self.assertFalse(health["options"]["unpinned"])
                self.assertEqual(
                    health["sourceHashes"]["contracts/fixtures/metadata-edge.json"],
                    hashlib.sha256(
                        (ROOT / "contracts/fixtures/metadata-edge.json").read_bytes()
                    ).hexdigest(),
                )
                with urlopen(root + "/api/songs") as response:
                    songs = json.load(response)
                    etag = response.headers["ETag"]
                self.assertEqual(songs["count"], 1)
                song = songs["songs"][0]
                self.assertEqual(song["songId"], "fixture-marathon")
                self.assertGreater(len(song["title"]), 40)
                self.assertEqual(song["durationSeconds"], 366)
                cached = Request(root + "/api/songs", headers={"If-None-Match": etag})
                with self.assertRaises(HTTPError) as not_modified:
                    urlopen(cached)
                self.assertEqual(not_modified.exception.code, 304)

                with urlopen(root + "/api/account/search?q=Fixture%20Edge&limit=10") as response:
                    results = json.load(response)["results"]
                self.assertEqual([player["accountId"] for player in results], ["fixture-edge"])
                profile_request = Request(
                    root + "/api/player/fixture-edge",
                    headers={"X-FST-Publication-Id": "7"},
                )
                with urlopen(profile_request) as response:
                    profile = json.load(response)
                self.assertEqual(profile["totalScores"], 1)
                score = profile["scores"][0]
                self.assertEqual(score["si"], song["songId"])
                self.assertEqual(score["sc"], 1_234_567)
                self.assertEqual(score["vlp"], "2026-09-20T12:34:56.1234567Z")
                with urlopen(
                    root + "/api/leaderboard/fixture-marathon/Solo_Guitar?top=10"
                ) as response:
                    chart = json.load(response)
                entry = chart["entries"][0]
                self.assertEqual(chart["count"], 1)
                self.assertEqual(chart["totalEntries"], score["te"])
                self.assertEqual(entry["accountId"], profile["accountId"])
                self.assertEqual(entry["score"], score["sc"])
                self.assertEqual(entry["accuracy"], score["acc"] * 1_000)
                self.assertEqual(entry["isFullCombo"], score["fc"])
                with urlopen(root + "/api/shop") as response:
                    shop = json.load(response)
                self.assertEqual(shop["count"], 1)
                self.assertEqual(shop["newSongs"], [song["songId"]])
                self.assertEqual(shop["songs"][0]["songId"], song["songId"])
                self.assertTrue(shop["songs"][0]["shopUrl"].startswith(
                    "https://www.fortnite.com/item-shop/jam-tracks/"
                ))
                for route in (
                    "/api/player/fixture-player-1",
                    "/api/leaderboard/fixture-pulse/Solo_Guitar",
                    "/api/leaderboard/fixture-marathon/Solo_Bass",
                ):
                    with self.subTest(route=route), self.assertRaises(HTTPError) as failure:
                        urlopen(root + route)
                    self.assertEqual(failure.exception.code, 404)
                selected = Request(
                    root + "/api/player/fixture-edge",
                    headers={"X-FST-Selected-Player": "fixture-edge"},
                )
                with self.assertRaises(HTTPError) as unsafe:
                    urlopen(selected)
                self.assertEqual(unsafe.exception.code, 400)
                with self.assertRaises(HTTPError) as post:
                    urlopen(Request(
                        root + "/api/player/fixture-edge/track", data=b"{}", method="POST"
                    ))
                self.assertEqual(post.exception.code, 405)
                with self.assertRaises(HTTPError) as ordinary:
                    urlopen(self.base + "/api/leaderboard/fixture-marathon/Solo_Guitar")
                self.assertEqual(ordinary.exception.code, 404)
            finally:
                edge.shutdown()
                worker.join(timeout=2)

    def test_public_path_artifacts_have_generation_etags_and_no_mutations(self):
        """Original JSON/PNG fixtures expose valid paths without a live service."""
        base = "/api/paths/fixture-pulse/Solo_Guitar/expert"
        with urlopen(self.base + base + "/data?generationId=fixture-path-generation") as response:
            path = json.load(response)
            text_etag = response.headers["ETag"]
            self.assertEqual(response.headers["X-FST-Publication-Id"], "7")
        self.assertEqual(path["schemaVersion"], 2)
        self.assertEqual(path["difficulty"], "expert")
        self.assertEqual(len(path["activations"]), 2)
        self.assertEqual(path["pathSummary"], "Two synthetic Expert activations")
        with urlopen(self.base + base + "?generationId=fixture-path-generation") as response:
            image = response.read()
            image_etag = response.headers["ETag"]
            self.assertEqual(response.headers["Content-Type"], "image/png")
        self.assertEqual(image, fixture_path_image("expert"))
        self.assertEqual(image[:8], b"\x89PNG\r\n\x1a\n")
        self.assertEqual(image[16:24], bytes.fromhex("00000100000003c0"))
        self.assertNotEqual(fixture_path_image("hard"), image)
        for route, etag in ((base + "/data", text_etag), (base, image_etag)):
            request = Request(self.base + route, headers={"If-None-Match": etag})
            with self.assertRaises(HTTPError) as cached:
                urlopen(request)
            self.assertEqual(cached.exception.code, 304)
        stale = Request(self.base + base, headers={"X-FST-Publication-Id": "6"})
        with self.assertRaises(HTTPError) as conflict:
            urlopen(stale)
        self.assertEqual(conflict.exception.code, 409)
        for route, expected in (
            (base + "/data?generationId=wrong", 404),
            ("/api/paths/fixture-orbit/Solo_Guitar/expert", 404),
            ("/api/paths/fixture-pulse/Solo_Guitar/medium/data", 404),
            ("/api/paths/fixture-pulse/Solo_PeripheralVocals/expert", 400),
            (base + "/data?generationId=fixture-path-generation&generationId=other", 400),
        ):
            with self.subTest(route=route), self.assertRaises(HTTPError) as failure:
                urlopen(self.base + route)
            self.assertEqual(failure.exception.code, expected)

    def test_hold_paths_holds_path_reads_until_released_or_expired(self):
        """`/__fixture__/hold-paths` holds a Paths read until released (issue #430)."""
        control = self.base + "/__fixture__/hold-paths"
        route = self.base + "/api/paths/fixture-pulse/Solo_Guitar/hard/data"
        with urlopen(control) as response:
            self.assertEqual(json.load(response), {"held": False, "waiting": 0})
        with urlopen(control + "?seconds=30") as response:
            self.assertEqual(json.load(response), {"held": True, "waiting": 0})
        answered = threading.Event()
        results: list[int] = []

        def read() -> None:
            # The body completes only on release; the headers come first (#620).
            with urlopen(route) as held:
                held.read()
                results.append(held.status)
            answered.set()

        reader = threading.Thread(target=read, daemon=True)
        reader.start()
        for _ in range(100):
            with urlopen(control) as response:
                status = json.load(response)
            if status["waiting"]:
                break
            threading.Event().wait(0.02)
        self.assertEqual(status, {"held": True, "waiting": 1})
        self.assertFalse(answered.wait(0.3), "A held path read was answered")
        # Other reads, and invalid path reads, are not held.
        with urlopen(self.base + "/api/publication") as response:
            self.assertEqual(response.status, 200)
        with self.assertRaises(HTTPError) as invalid:
            urlopen(self.base + "/api/paths/fixture-pulse/Solo_Guitar/extreme")
        self.assertEqual(invalid.exception.code, 400)
        with urlopen(control + "?seconds=0") as response:
            self.assertFalse(json.load(response)["held"])
        self.assertTrue(answered.wait(5), "Releasing did not answer the held read")
        reader.join(timeout=2)
        self.assertEqual(results, [200])
        with urlopen(control) as response:
            self.assertEqual(json.load(response), {"held": False, "waiting": 0})
        # A hold expires on its own, so a test that dies mid-hold cannot stall the listener.
        with urlopen(control + "?seconds=1"):
            pass
        with urlopen(route, timeout=10) as response:
            self.assertEqual(response.status, 200)
        for bad in ("?seconds=241", "?seconds=-1", "?seconds=x", "?seconds=1&seconds=2", "?other=1"):
            with self.subTest(query=bad), self.assertRaises(HTTPError) as failure:
                urlopen(control + bad)
            self.assertEqual(failure.exception.code, 400)

    def test_hold_paths_form_holds_only_that_forms_reads(self):
        """`hold-paths?form=data` holds the table read while the image answers (issue #649)."""
        control = self.base + "/__fixture__/hold-paths"
        data = self.base + "/api/paths/fixture-pulse/Solo_Guitar/hard/data"
        image = self.base + "/api/paths/fixture-pulse/Solo_Guitar/hard"
        with urlopen(control + "?seconds=30&form=data") as response:
            self.assertEqual(json.load(response), {"held": True, "waiting": 0})
        answered = threading.Event()

        def read() -> None:
            with urlopen(data) as held:
                held.read()
            answered.set()

        reader = threading.Thread(target=read, daemon=True)
        reader.start()
        for _ in range(100):
            with urlopen(control) as response:
                status = json.load(response)
            if status["waiting"]:
                break
            threading.Event().wait(0.02)
        self.assertEqual(status, {"held": True, "waiting": 1})
        # The image is not held, and answering it parks nothing.
        with urlopen(image, timeout=5) as response:
            self.assertEqual(response.status, 200)
            self.assertTrue(response.read().startswith(b"\x89PNG"))
        self.assertFalse(answered.wait(0.3), "The held table read was answered")
        with urlopen(control) as response:
            self.assertEqual(json.load(response), {"held": True, "waiting": 1})
        with urlopen(control + "?seconds=0") as response:
            self.assertFalse(json.load(response)["held"])
        self.assertTrue(answered.wait(5), "Releasing did not answer the held table read")
        reader.join(timeout=2)
        # An image-only hold leaves the table free.
        with urlopen(control + "?seconds=30&form=image"):
            pass
        with urlopen(data, timeout=5) as response:
            self.assertEqual(response.status, 200)
        with urlopen(control + "?seconds=0"):
            pass
        for bad in ("?form=data", "?seconds=5&form=png", "?seconds=5&form=data&form=image"):
            with self.subTest(query=bad), self.assertRaises(HTTPError) as failure:
                urlopen(control + bad)
            self.assertEqual(failure.exception.code, 400)

    def test_held_path_read_keeps_its_connection_alive(self):
        """A held read sends headers, then body bytes, never idling a client out (#620)."""
        port = self.server.server_port
        for route, kind in (("/api/paths/fixture-pulse/Solo_Guitar/hard/data", b"application/json"),
                            ("/api/paths/fixture-pulse/Solo_Guitar/hard", b"image/png")):
            with self.subTest(route=route), patch("tools.mock_service.PATH_HOLD_KEEPALIVE_SECONDS", 0.05):
                with urlopen(self.base + "/__fixture__/hold-paths?seconds=30"):
                    pass
                with socket.create_connection(("127.0.0.1", port), timeout=5) as client:
                    client.sendall(f"GET {route} HTTP/1.1\r\nHost: fixture\r\n\r\n".encode())
                    received = b""
                    while b"\r\n\r\n" not in received:
                        received += client.recv(4096)
                    head, body = received.split(b"\r\n\r\n", 1)
                    self.assertIn(b" 200 ", head.split(b"\r\n")[0])
                    self.assertIn(kind, head)
                    length = int(next(line.split(b":")[1] for line in head.split(b"\r\n")
                                      if line.lower().startswith(b"content-length")))
                    # Body bytes keep arriving while held, but never the whole body.
                    for _ in range(3):
                        body += client.recv(1)
                    self.assertEqual(len(body), 3)
                    with urlopen(self.base + "/__fixture__/hold-paths") as response:
                        self.assertEqual(json.load(response), {"held": True, "waiting": 1})
                    with urlopen(self.base + "/__fixture__/hold-paths?seconds=0"):
                        pass
                    while len(body) < length:
                        chunk = client.recv(65536)
                        self.assertTrue(chunk, "The held read closed before its body ended")
                        body += chunk
                    self.assertEqual(len(body), length)
                    if kind == b"application/json":
                        self.assertEqual(json.loads(body)["difficulty"], "hard")
                    else:
                        self.assertTrue(body.startswith(b"\x89PNG"))
                with urlopen(self.base + "/__fixture__/hold-paths") as response:
                    self.assertEqual(json.load(response), {"held": False, "waiting": 0})

    def test_dense_shop_serves_three_distinct_offers_and_a_loopback_browser_page(self):
        """The native Shop journey can measure three offers and recognize the browser page."""
        with urlopen(self.base + "/api/shop") as response:
            etag = response.headers["ETag"]
        self.server.shop_dense = True
        with urlopen(self.base + "/api/shop") as response:
            dense = json.load(response)
            self.assertNotEqual(response.headers["ETag"], etag)
        self.assertEqual(dense["count"], 3)
        self.assertEqual(len({offer["songId"] for offer in dense["songs"]}), 3)
        with urlopen(self.base + "/__fixture__/shop-browser") as response:
            self.assertEqual(response.headers.get_content_type(), "text/html")
            self.assertIn(b"<h1>Fixture Item Shop</h1>", response.read())

    def test_public_shop_feed_is_synthetic_pinned_and_explicit_on_errors(self):
        """Shop badge states and every failure are distinct from an empty feed."""
        with urlopen(self.base + "/api/shop") as response:
            shop = json.load(response)
            etag = response.headers["ETag"]
            self.assertEqual(response.headers["X-FST-Publication-Id"], "7")
        self.assertEqual(shop["count"], 2)
        self.assertEqual(sum(song["isNew"] for song in shop["songs"]), 1)
        self.assertEqual(sum(song["leavingTomorrow"] for song in shop["songs"]), 1)
        self.assertTrue(all(
            song["shopUrl"].startswith("https://www.fortnite.com/item-shop/jam-tracks/")
            for song in shop["songs"]
        ))
        request = Request(self.base + "/api/shop", headers={"If-None-Match": etag})
        with self.assertRaises(HTTPError) as cached:
            urlopen(request)
        self.assertEqual(cached.exception.code, 304)
        self.assertEqual(cached.exception.headers["X-FST-Publication-Id"], "7")
        request = Request(self.base + "/api/shop", headers={"X-FST-Publication-Id": "6"})
        with self.assertRaises(HTTPError) as stale:
            urlopen(request)
        self.assertEqual(stale.exception.code, 409)
        with urlopen(self.base + "/api/shop?scenario=empty") as response:
            self.assertEqual(json.load(response)["count"], 0)
        with urlopen(self.base + "/api/songs?scenario=shop-empty") as response:
            self.assertEqual(json.load(response)["count"], 2)
        with urlopen(self.base + "/api/shop?scenario=shop-empty") as response:
            self.assertEqual(json.load(response)["count"], 0)
        with urlopen(self.base + "/api/songs?scenario=shop-error") as response:
            self.assertEqual(json.load(response)["count"], 2)
        with urlopen(self.base + "/api/songs?scenario=shop-single") as response:
            self.assertEqual(json.load(response)["count"], 2)
        with urlopen(self.base + "/api/shop?scenario=shop-single") as response:
            single = json.load(response)
            self.assertEqual(single["count"], 1)
            self.assertEqual(single["songs"][0]["songId"], "fixture-pulse")
        with urlopen(self.base + "/api/shop?scenario=art-white") as response:
            self.assertEqual(
                json.load(response)["songs"][0]["albumArt"],
                "/__fixture__/art/white.png"
            )
        for route, expected in (
            ("/api/shop?scenario=error", 503),
            ("/api/shop?scenario=shop-error", 503),
            ("/api/shop?scenario=unknown", 400),
            ("/api/shop?scenario=empty&scenario=demo", 400),
        ):
            with self.subTest(route=route), self.assertRaises(HTTPError) as failure:
                urlopen(self.base + route)
            self.assertEqual(failure.exception.code, expected)

    def test_conflict_and_mutations_are_rejected(self):
        """Stale readers retry; no POST can change a real profile or fixture."""
        request = Request(
            self.base + "/api/songs", headers={"X-FST-Publication-Id": "6"}
        )
        with self.assertRaises(HTTPError) as error:
            urlopen(request)
        self.assertEqual(error.exception.code, 409)
        self.assertEqual(json.load(error.exception)["status"], "publication_changed")
        stale_chart = Request(
            self.base + "/api/leaderboard/fixture-pulse/Solo_Guitar?top=25&offset=0",
            headers={"X-FST-Publication-Id": "6"},
        )
        with self.assertRaises(HTTPError) as error:
            urlopen(stale_chart)
        self.assertEqual(error.exception.code, 409)
        post = Request(self.base + "/api/player/test/track", data=b"{}", method="POST")
        with self.assertRaises(HTTPError) as error:
            urlopen(post)
        self.assertEqual(error.exception.code, 405)
        for path, expected in (
            ("/api/songs?scenario=unknown", 400),
            ("/api/songs?scenario=error", 503),
            ("/api/leaderboard/fixture-pulse/Solo_Guitar?top=0", 400),
            ("/api/leaderboard/fixture-pulse/Solo_Guitar?top=2&top=3", 400),
            ("/api/leaderboard/fixture-pulse/Solo_Guitar?leeway=nan", 400),
            ("/api/leaderboard/fixture-pulse/UnknownChart", 404),
        ):
            with self.subTest(path=path), self.assertRaises(HTTPError) as response:
                urlopen(self.base + path)
            self.assertEqual(response.exception.code, expected)

    def test_unpinned_rollover_retains_headerless_response_provenance(self):
        """A separate listener reproduces the deployed template's unpinned mode."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler, unpinned=True, rollover_on_read=2
        ) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            base = f"http://127.0.0.1:{server.server_port}"
            try:
                with urlopen(base + "/api/publication") as response:
                    self.assertEqual(json.load(response)["publicationId"], 7)
                    self.assertIsNone(response.headers.get("X-FST-Publication-Id"))
                with urlopen(base + "/api/songs") as response:
                    self.assertEqual(json.load(response)["count"], 2)
                    self.assertIsNone(response.headers.get("X-FST-Publication-Id"))
                with urlopen(base + "/api/publication") as response:
                    self.assertEqual(json.load(response)["publicationId"], 8)
                with urlopen(base + "/api/songs") as response:
                    self.assertEqual(json.load(response)["count"], 2)
                    self.assertIsNone(response.headers.get("X-FST-Publication-Id"))
            finally:
                server.shutdown()
                thread.join(timeout=2)

    def test_explicit_rollover_waits_for_loaded_detail_and_changes_only_once(self):
        """Concurrent bootstrap reads cannot consume a later user-triggered change."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler,
            unpinned=True, rollover_on_command=True,
        ) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            root = f"http://127.0.0.1:{server.server_port}"
            try:
                with urlopen(root + "/__fixture__/health") as response:
                    options = json.load(response)["options"]
                self.assertTrue(options["unpinned"])
                self.assertTrue(options["rolloverOnCommand"])
                self.assertIsNone(options["rolloverOnRead"])
                for _ in range(4):
                    with urlopen(root + "/api/publication") as response:
                        self.assertEqual(json.load(response)["publicationId"], 7)
                    with urlopen(root + "/api/songs") as response:
                        songs = json.load(response)
                        self.assertEqual(songs["count"], 2)
                        self.assertEqual(songs["songs"][1]["title"], "Fixture Orbit")
                        self.assertEqual(response.headers["ETag"], '"fst-fixture-songs-v1"')
                        self.assertIsNone(response.headers.get("X-FST-Publication-Id"))
                unsafe = Request(
                    root + "/__fixture__/advance-publication",
                    headers={"X-FST-Selected-Player": "fixture-player-1"},
                )
                with self.assertRaises(HTTPError) as blocked:
                    urlopen(unsafe)
                self.assertEqual(blocked.exception.code, 400)
                with urlopen(root + "/api/publication") as response:
                    self.assertEqual(json.load(response)["publicationId"], 7)
                with urlopen(root + "/__fixture__/advance-publication") as response:
                    self.assertEqual(json.load(response), {"publicationId": 8})
                with urlopen(root + "/api/publication") as response:
                    self.assertEqual(json.load(response)["publicationId"], 8)
                with urlopen(root + "/api/songs") as response:
                    songs = json.load(response)
                    self.assertEqual(songs["count"], 2)
                    self.assertEqual(songs["songs"][1]["title"], "Fixture Orbit (v8)")
                    self.assertEqual(response.headers["ETag"], '"fst-fixture-songs-rollover-v8"')
                    self.assertIsNone(response.headers.get("X-FST-Publication-Id"))
                with self.assertRaises(HTTPError) as repeated:
                    urlopen(root + "/__fixture__/advance-publication")
                self.assertEqual(repeated.exception.code, 409)
                with self.assertRaises(HTTPError) as ordinary:
                    urlopen(self.base + "/__fixture__/advance-publication")
                self.assertEqual(ordinary.exception.code, 404)
            finally:
                server.shutdown()
                worker.join(timeout=2)

    def test_explicit_rollover_unchanged_mode_keeps_songs_identical(self):
        """The explicit unchanged mode preserves the demo Songs bytes at publication 8."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler,
            unpinned=True, rollover_on_command=True,
        ) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            root = f"http://127.0.0.1:{server.server_port}"
            try:
                with urlopen(root + "/api/songs") as response:
                    before = response.read()
                    before_etag = response.headers["ETag"]
                with self.assertRaises(HTTPError) as invalid:
                    urlopen(root + "/__fixture__/advance-publication?unchanged=yes")
                self.assertEqual(invalid.exception.code, 400)
                with urlopen(
                    root + "/__fixture__/advance-publication?unchanged=1"
                ) as response:
                    self.assertEqual(json.load(response), {"publicationId": 8})
                with urlopen(root + "/api/songs") as response:
                    self.assertEqual(response.read(), before)
                    self.assertEqual(response.headers["ETag"], before_etag)
            finally:
                server.shutdown()
                worker.join(timeout=2)

    def test_rollover_fixture_rejects_unknown_advance_query(self):
        """Advance accepts only the single documented unchanged query."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler,
            unpinned=True, rollover_on_command=True,
        ) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            root = f"http://127.0.0.1:{server.server_port}"
            try:
                with self.assertRaises(HTTPError) as invalid:
                    urlopen(root + "/__fixture__/advance-publication?other=1")
                self.assertEqual(invalid.exception.code, 400)
            finally:
                server.shutdown()
                worker.join(timeout=2)

    def test_pinned_join_rollover_keeps_shop_player_and_failed_songs_distinct(self):
        """New pinned Shop/profile succeed while all new Songs reads fail explicitly."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler,
            rollover_on_command=True, mismatched_shop_rollover=True,
        ) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            root = f"http://127.0.0.1:{server.server_port}"
            try:
                with urlopen(root + "/__fixture__/health") as response:
                    options = json.load(response)["options"]
                self.assertFalse(options["unpinned"])
                self.assertTrue(options["rolloverOnCommand"])
                self.assertTrue(options["mismatchedShopRollover"])
                with urlopen(root + "/api/publication") as response:
                    self.assertEqual(json.load(response)["publicationId"], 7)
                    self.assertEqual(response.headers["X-FST-Publication-Id"], "7")
                with urlopen(root + "/api/songs") as response:
                    self.assertEqual(json.load(response)["count"], 2)
                    old_etag = response.headers["ETag"]
                with urlopen(root + "/api/shop") as response:
                    self.assertEqual(json.load(response)["count"], 2)
                    self.assertEqual(response.headers["X-FST-Publication-Id"], "7")
                    old_shop_etag = response.headers["ETag"]
                with urlopen(root + "/api/player/fixture-player-2") as response:
                    first_profile = json.load(response)
                    self.assertEqual(first_profile["totalScores"], 3)
                    self.assertEqual(
                        next(score["sc"] for score in first_profile["scores"]
                             if score["si"] == "fixture-pulse" and score["ins"] == "01"),
                        99_800,
                    )
                with urlopen(
                    root + "/api/leaderboard/fixture-pulse/Solo_Guitar?top=2&offset=0"
                ) as response:
                    self.assertEqual(
                        [entry["score"] for entry in json.load(response)["entries"]],
                        [99_900, 99_800],
                    )
                with self.assertRaises(HTTPError) as selected_header:
                    urlopen(Request(
                        root + "/__fixture__/advance-publication",
                        headers={"X-FST-Selected-Player": "fixture-player-2"},
                    ))
                self.assertEqual(selected_header.exception.code, 400)
                with self.assertRaises(HTTPError) as unsupported:
                    urlopen(root + "/api/shop?scenario=shop-empty")
                self.assertEqual(unsupported.exception.code, 400)
                with urlopen(root + "/api/publication") as response:
                    self.assertEqual(json.load(response)["publicationId"], 7)
                with urlopen(root + "/__fixture__/advance-publication") as response:
                    self.assertEqual(json.load(response), {"publicationId": 8})
                with urlopen(root + "/api/publication") as response:
                    self.assertEqual(json.load(response)["publicationId"], 8)
                    self.assertEqual(response.headers["X-FST-Publication-Id"], "8")
                with self.assertRaises(HTTPError) as stale:
                    urlopen(Request(
                        root + "/api/shop", headers={"X-FST-Publication-Id": "7"}
                    ))
                self.assertEqual(stale.exception.code, 409)
                with urlopen(Request(
                    root + "/api/shop", headers={"X-FST-Publication-Id": "8"}
                )) as response:
                    shop = json.load(response)
                    self.assertEqual(response.headers["X-FST-Publication-Id"], "8")
                    self.assertNotEqual(response.headers["ETag"], old_shop_etag)
                self.assertEqual(shop["count"], 1)
                self.assertEqual(
                    [offer["songId"] for offer in shop["songs"]], ["fixture-pulse"]
                )
                with urlopen(Request(
                    root + "/api/player/fixture-player-2",
                    headers={"X-FST-Publication-Id": "8"},
                )) as response:
                    self.assertEqual(response.headers["X-FST-Publication-Id"], "8")
                    new_profile = json.load(response)
                    self.assertEqual(new_profile["totalScores"], 3)
                    self.assertEqual(
                        next(score["sc"] for score in new_profile["scores"]
                             if score["si"] == "fixture-pulse" and score["ins"] == "01"),
                        99_850,
                    )
                    self.assertEqual(
                        next(score["sc"] for score in new_profile["scores"]
                             if score["si"] == "fixture-pulse" and score["ins"] == "04"),
                        88_800,
                    )
                with urlopen(Request(
                    root + "/api/leaderboard/fixture-pulse/Solo_Guitar?top=2&offset=0",
                    headers={"X-FST-Publication-Id": "8"},
                )) as response:
                    self.assertEqual(response.headers["X-FST-Publication-Id"], "8")
                    self.assertEqual(
                        [(entry["rank"], entry["score"])
                         for entry in json.load(response)["entries"]],
                        [(1, 99_900), (2, 99_850)],
                    )
                with self.assertRaises(HTTPError) as missing:
                    urlopen(Request(
                        root + "/api/songs",
                        headers={
                            "X-FST-Publication-Id": "8",
                            "If-None-Match": old_etag,
                        },
                    ))
                self.assertEqual(missing.exception.code, 503)
                self.assertEqual(
                    missing.exception.headers["X-FST-Publication-Id"], "8"
                )
                with urlopen(root + "/__fixture__/publication-join-reads") as response:
                    self.assertEqual(json.load(response), {
                        "shop": 8, "player": 8, "failedSongs": 8,
                    })
                with self.assertRaises(HTTPError) as repeated:
                    urlopen(root + "/__fixture__/advance-publication")
                self.assertEqual(repeated.exception.code, 409)
            finally:
                server.shutdown()
                worker.join(timeout=2)
        with self.assertRaises(HTTPError) as ordinary:
            urlopen(self.base + "/__fixture__/publication-join-reads")
        self.assertEqual(ordinary.exception.code, 404)
        with self.assertRaisesRegex(ValueError, "explicit command"):
            FixtureServer(
                ("127.0.0.1", 0), FixtureHandler,
                mismatched_shop_rollover=True,
            )
        with self.assertRaisesRegex(ValueError, "persistent fixture mode"):
            FixtureServer(
                ("127.0.0.1", 0), FixtureHandler, unpinned=True,
                rollover_on_command=True, mismatched_shop_rollover=True,
            )

    def test_artwork_failure_fixtures_are_isolated_and_bounded(self):
        """Unavailable art is synthetic; ordinary song fixture remains unchanged."""
        for scenario, expected_count in (("art-error", 2), ("art-skip", 3)):
            with self.subTest(scenario=scenario):
                with urlopen(self.base + "/api/songs?scenario=" + scenario) as response:
                    catalogue = json.load(response)
                self.assertEqual(catalogue["count"], expected_count)
                self.assertTrue(any(
                    "/unavailable-" in song.get("albumArt", "")
                    for song in catalogue["songs"]
                ))
        with self.assertRaises(HTTPError) as missing:
            urlopen(self.base + "/__fixture__/art/unavailable-middle.png")
        self.assertEqual(missing.exception.code, 404)
        self.assertEqual(DEMO_SONGS["count"], 2)

    def test_white_cover_fixture_exposes_score_failure_only_for_white_song(self):
        """A worst-case white cover and failed chart are isolated to one scenario."""
        with urlopen(self.base + "/api/songs?scenario=art-white") as response:
            catalogue = json.load(response)
        self.assertEqual(catalogue["count"], 1)
        self.assertEqual(catalogue["songs"][0]["songId"], "fixture-white")
        self.assertEqual(
            catalogue["songs"][0]["albumArt"], "/__fixture__/art/white.png"
        )
        with urlopen(self.base + "/__fixture__/art/white.png") as response:
            self.assertEqual(response.read(), fixture_artwork("white"))
        self.assertNotEqual(fixture_artwork("white"), fixture_artwork("pulse"))
        with self.assertRaises(HTTPError) as failed:
            urlopen(self.base + "/api/leaderboard/fixture-white/Solo_Guitar?top=25&offset=0")
        self.assertEqual(failed.exception.code, 503)
        with urlopen(self.base + "/api/songs") as response:
            self.assertEqual(json.load(response)["count"], 2)

    def test_rail_artwork_fixture_serves_two_distinct_light_covers(self):
        """A pair of loadable covers lets the resting-rail journey exercise motion."""
        with urlopen(self.base + "/api/songs?scenario=art-rail") as response:
            catalogue = json.load(response)
        self.assertEqual(catalogue["count"], 2)
        covers = []
        for song in catalogue["songs"]:
            with urlopen(self.base + song["albumArt"]) as response:
                self.assertEqual(response.headers.get_content_type(), "image/png")
                covers.append(response.read())
        self.assertEqual(len(set(covers)), 2)

    def test_initial_white_failure_recovers_without_changing_publication(self):
        """First-run catalogue 503 must not hide the next same-generation white art."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler, fail_first_white_catalogue=True
        ) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            base = f"http://127.0.0.1:{server.server_port}"
            try:
                with urlopen(base + "/api/publication") as response:
                    self.assertEqual(json.load(response)["publicationId"], 7)
                with self.assertRaises(HTTPError) as failed:
                    urlopen(base + "/api/songs?scenario=art-white")
                self.assertEqual(failed.exception.code, 503)
                with urlopen(base + "/api/songs?scenario=art-white") as response:
                    catalogue = json.load(response)
                self.assertEqual(catalogue["songs"][0]["songId"], "fixture-white")
                self.assertEqual(server.publication_id, 7)
                with urlopen(base + "/api/songs?scenario=art-white") as response:
                    self.assertEqual(json.load(response)["count"], 1)
            finally:
                server.shutdown()
                thread.join(timeout=2)

    def test_unpinned_one_shot_listener_exits_after_first_valid_catalogue(self):
        """A true loopback connection failure follows one typed headerless read."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler,
            unpinned=True, stop_after_first_songs=True,
        ) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            base = f"http://127.0.0.1:{server.server_port}"
            with urlopen(base + "/api/publication") as response:
                self.assertFalse(json.load(response)["pinningEnabled"])
            with urlopen(base + "/api/songs") as response:
                self.assertEqual(json.load(response)["count"], 2)
                self.assertIsNone(response.headers.get("X-FST-Publication-Id"))
            thread.join(timeout=3)
            self.assertFalse(thread.is_alive(), "The fixture did not close its listener")
        with self.assertRaises(URLError):
            urlopen(base + "/api/songs", timeout=2)

    def test_unpinned_one_shot_chart_stops_only_after_valid_full_page(self):
        """A Detail preview must not use up the first full-page offline fixture."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler,
            unpinned=True, stop_after_first_score=True,
        ) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            base = f"http://127.0.0.1:{server.server_port}"
            with urlopen(base + "/api/publication") as response:
                self.assertFalse(json.load(response)["pinningEnabled"])
            with urlopen(base + "/api/songs") as response:
                self.assertEqual(json.load(response)["count"], 2)
            with urlopen(base + "/__fixture__/health") as response:
                self.assertTrue(json.load(response)["ready"])
            with urlopen(
                base + "/api/leaderboard/fixture-pulse/Solo_Guitar?top=10&offset=0"
            ) as response:
                self.assertEqual(json.load(response)["count"], 10)
            with urlopen(base + "/__fixture__/health") as response:
                self.assertTrue(json.load(response)["ready"])
            with urlopen(
                base + "/api/leaderboard/fixture-pulse/Solo_Guitar?top=25&offset=0"
            ) as response:
                self.assertEqual(json.load(response)["count"], 25)
                self.assertIsNone(response.headers.get("X-FST-Publication-Id"))
            thread.join(timeout=3)
            self.assertFalse(thread.is_alive(), "Chart fixture did not stop after its response")
        with self.assertRaises(URLError):
            urlopen(base + "/api/leaderboard/fixture-pulse/Solo_Guitar", timeout=2)

    def test_unpinned_one_shot_shop_stops_after_valid_feed_only(self):
        """A Shop-only listener must leave Songs and invalid queries usable first."""
        with FixtureServer(
            ("127.0.0.1", 0), FixtureHandler,
            unpinned=True, stop_after_first_shop=True,
        ) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            base = f"http://127.0.0.1:{server.server_port}"
            with urlopen(base + "/api/publication") as response:
                self.assertFalse(json.load(response)["pinningEnabled"])
            with urlopen(base + "/api/songs") as response:
                self.assertEqual(json.load(response)["count"], 2)
            with self.assertRaises(HTTPError) as invalid:
                urlopen(base + "/api/shop?scenario=unknown")
            self.assertEqual(invalid.exception.code, 400)
            with self.assertRaises(HTTPError) as unarmed:
                urlopen(base + "/__fixture__/shop-visible")
            self.assertEqual(unarmed.exception.code, 409)
            with urlopen(base + "/__fixture__/health") as response:
                self.assertTrue(json.load(response)["ready"])
            with urlopen(base + "/api/shop") as response:
                self.assertEqual(json.load(response)["count"], 2)
                self.assertIsNone(response.headers.get("X-FST-Publication-Id"))
            with urlopen(base + "/__fixture__/health") as response:
                self.assertTrue(json.load(response)["ready"])
            with urlopen(base + "/__fixture__/art/pulse.png") as response:
                self.assertEqual(response.read()[:8], b"\x89PNG\r\n\x1a\n")
            with urlopen(base + "/__fixture__/health") as response:
                self.assertTrue(json.load(response)["ready"])
            with urlopen(base + "/__fixture__/art/orbit.png") as response:
                self.assertEqual(response.read()[:8], b"\x89PNG\r\n\x1a\n")
            with urlopen(base + "/__fixture__/shop-visible") as response:
                self.assertTrue(json.load(response)["stopping"])
            thread.join(timeout=3)
            self.assertFalse(thread.is_alive(), "The Shop listener stayed online")
        with self.assertRaises(URLError):
            urlopen(base + "/api/shop", timeout=2)

    def test_optional_app_version_and_structured_action_errors(self):
        """Every callable /api/* route accepts optional appVersion and emits key/action errors."""
        with urlopen(self.base + "/api/songs?appVersion=2612.15.01") as response:
            self.assertEqual(json.load(response)["count"], 2)
        with urlopen(self.base + "/api/account/search?q=Fixture&limit=2&appVersion=2612.15.01") as response:
            self.assertTrue(json.load(response)["results"])
        with self.assertRaises(HTTPError) as bad_ver:
            urlopen(self.base + "/api/songs?appVersion=not-a-version")
        self.assertEqual(bad_ver.exception.code, 400)
        self.assertEqual(json.load(bad_ver.exception), {
            "errorCode": 1001,
            "errorKey": "invalid_app_version",
            "action": "show_unexpected_error",
        })

        try:
            req = Request(
                self.base + "/__fixture__/api-error?mode=update-app&minAppVersion=2612.20.01",
                method="POST",
            )
            with urlopen(req) as response:
                self.assertEqual(json.load(response)["mode"], "update-app")
            # Callers omitting appVersion stay unaffected (backward compatibility).
            with urlopen(self.base + "/api/songs") as response:
                self.assertEqual(json.load(response)["count"], 2)
            # Callers below minAppVersion receive 426 + update_app action payload.
            with self.assertRaises(HTTPError) as outdated:
                urlopen(self.base + "/api/songs?appVersion=2612.15.01")
            self.assertEqual(outdated.exception.code, 426)
            self.assertEqual(json.load(outdated.exception), {
                "errorCode": 2001,
                "errorKey": "app_update_required",
                "action": "update_app",
                "minAppVersion": "2612.20.01",
            })

            unexpected_req = Request(
                self.base + "/__fixture__/api-error?mode=unexpected",
                method="POST",
            )
            with urlopen(unexpected_req):
                pass
            with self.assertRaises(HTTPError) as unexpected:
                urlopen(self.base + "/api/features?appVersion=2612.15.01")
            self.assertEqual(unexpected.exception.code, 500)
            self.assertEqual(json.load(unexpected.exception), {
                "errorCode": 1000,
                "errorKey": "unexpected_error",
                "action": "show_unexpected_error",
            })
        finally:
            reset_req = Request(
                self.base + "/__fixture__/api-error?mode=none",
                method="POST",
            )
            with urlopen(reset_req):
                pass


if __name__ == "__main__":
    unittest.main()

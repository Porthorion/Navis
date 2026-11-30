#!/usr/bin/env python3
"""Focused checks for the auth lifecycle fixture's opt-in options."""

import json
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.error
import urllib.request
from pathlib import Path

SERVER = Path(__file__).resolve().parent / "auth_lifecycle_fixture_server.py"


class FixtureServer:
    """A fixture server on an ephemeral port, ready when its handshake exists."""

    def __init__(self, *options):
        self.temp = tempfile.TemporaryDirectory(prefix="navis-fixture-")
        root = Path(self.temp.name)
        self.handshake = root / "handshake.json"
        self.request_log = root / "requests.jsonl"
        self.process = subprocess.Popen(
            [
                sys.executable,
                str(SERVER),
                "--handshake", str(self.handshake),
                "--failure-flag", str(root / "unused-failure-flag"),
                "--request-log", str(self.request_log),
                *options,
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
        )
        try:
            self._wait_for_handshake()
        except BaseException:
            self.close()
            raise
        self.url = f"http://127.0.0.1:{self.info['port']}"

    def _wait_for_handshake(self):
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            if self.handshake.exists():
                try:
                    self.info = json.loads(self.handshake.read_text(encoding="utf-8"))
                    return
                except json.JSONDecodeError:
                    pass  # caught mid-write; read again
            if self.process.poll() is not None:
                stderr = self.process.stderr.read().decode(errors="replace")
                raise AssertionError(f"fixture exited before its handshake: {stderr}")
            time.sleep(0.02)
        raise AssertionError("fixture did not write its handshake")

    def get(self, endpoint, **query):
        params = "&".join(f"{key}={value}" for key, value in query.items())
        url = f"{self.url}/rest/{endpoint}.view" + (f"?{params}" if params else "")
        return urllib.request.urlopen(url, timeout=15)

    def close(self):
        if self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        self.process.stderr.close()
        self.temp.cleanup()


class FixtureOptionsTest(unittest.TestCase):
    def start(self, *options):
        server = FixtureServer(*options)
        self.addCleanup(server.close)
        return server

    def payload(self, server, endpoint, **query):
        with server.get(endpoint, **query) as response:
            return json.load(response)["subsonic-response"]

    def test_default_get_playlists_stays_empty(self):
        server = self.start()
        body = self.payload(server, "getPlaylists")
        self.assertEqual(body["playlists"]["playlist"], [])

    def test_default_get_playlist_keeps_the_unsupported_fallback(self):
        server = self.start()
        body = self.payload(server, "getPlaylist", id="fixture-playlist-1")
        self.assertEqual(body["status"], "failed")
        self.assertEqual(body["error"], {"code": 70, "message": "Not supported"})

    def test_playlists_expose_entries(self):
        server = self.start("--playlists", "2")
        playlists = self.payload(server, "getPlaylists")["playlists"]["playlist"]
        self.assertEqual([row["id"] for row in playlists],
                         ["fixture-playlist-1", "fixture-playlist-2"])
        self.assertEqual([row["name"] for row in playlists],
                         ["Fixture Playlist 1", "Fixture Playlist 2"])
        self.assertEqual(playlists[0]["songCount"], 1)
        self.assertEqual(playlists[0]["duration"], 4)
        self.assertEqual(playlists[0]["owner"], "diagnostics")
        self.assertTrue(playlists[0]["public"])
        self.assertEqual(playlists[0]["created"], "2026-01-01T00:00:00Z")
        self.assertEqual(playlists[0]["changed"], "2026-01-01T00:00:00Z")

        detail = self.payload(server, "getPlaylist", id="fixture-playlist-2")["playlist"]
        self.assertEqual(detail["id"], "fixture-playlist-2")
        self.assertEqual([entry["id"] for entry in detail["entry"]], ["fixture-song"])

    def test_playlist_delay_is_honoured(self):
        server = self.start("--playlists", "1", "--playlist-delay", "0.3")
        started = time.monotonic()
        self.payload(server, "getPlaylist", id="fixture-playlist-1")
        self.assertGreaterEqual(time.monotonic() - started, 0.3)

    def test_dead_song_stream_fails_and_another_song_plays(self):
        server = self.start("--dead-song", "fixture-song")
        for endpoint in ("stream", "download"):
            with self.assertRaises(urllib.error.HTTPError) as failure:
                server.get(endpoint, id="fixture-song")
            self.assertEqual(failure.exception.code, 500)
            self.assertEqual(failure.exception.read(), b"")
            failure.exception.close()

        with server.get("stream", id="fixture-other-song") as response:
            self.assertEqual(response.status, 200)
            self.assertEqual(response.headers["Content-Type"], "audio/wav")
            self.assertTrue(response.read().startswith(b"RIFF"))

        logged = [json.loads(line) for line in server.request_log.read_text().splitlines()]
        media = [row for row in logged if row["endpoint"] in {"stream", "download"}]
        self.assertEqual([(row["endpoint"], row["query"]["id"]) for row in media],
                         [("stream", "fixture-song"), ("download", "fixture-song")])

    def test_log_media_records_every_stream_hit(self):
        server = self.start("--log-media")
        for song in ("fixture-song", "fixture-song", "fixture-other-song"):
            with server.get("stream", id=song) as response:
                response.read()
        logged = [json.loads(line) for line in server.request_log.read_text().splitlines()]
        self.assertEqual([row["query"]["id"] for row in logged if row["endpoint"] == "stream"],
                         ["fixture-song", "fixture-song", "fixture-other-song"])

    def test_stream_first_byte_delay_is_honoured(self):
        server = self.start("--stream-first-byte-delay", "0.3")
        started = time.monotonic()
        with server.get("stream", id="fixture-song") as response:
            response.read(1)
        elapsed = time.monotonic() - started
        self.assertEqual(response.status, 200)
        self.assertGreaterEqual(elapsed, 0.3)

    def test_external_songs_flags_every_downloads_catalog_song(self):
        server = self.start("--scenario", "downloads", "--song-count", "8",
                            "--external-songs")
        album = self.payload(server, "getAlbum", id="fixture-album")["album"]
        self.assertEqual(8, len(album["song"]))
        self.assertEqual({True}, {song.get("isExternal") for song in album["song"]})
        self.assertTrue(album.get("isExternal"))
        artist = self.payload(server, "getArtist", id="fixture-artist")["artist"]
        self.assertTrue(artist.get("isExternal"))
        self.assertEqual({True}, {a.get("isExternal") for a in artist["album"]})

    def test_external_songs_is_off_by_default(self):
        server = self.start("--scenario", "downloads", "--song-count", "8")
        songs = self.payload(server, "getAlbum", id="fixture-album")["album"]["song"]
        self.assertEqual(8, len(songs))
        self.assertEqual({None}, {song.get("isExternal") for song in songs})


if __name__ == "__main__":
    unittest.main()

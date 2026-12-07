# Sonos public device fixtures

Real-device data only (no Sonos hardware exists for this project). Downloaded with curl from raw.githubusercontent.com at the
pinned commits below and used as data. The Python household emulator (`ops/casting-1-6/evidence/sonos-emu`, private) replays
and extends them. **captured** = taken from these public real-device sources; **inferred** = our guess, never presented as fact.

| File | Source (pinned) | Licence | What it is |
|---|---|---|---|
| `ha/zgs_group.xml`, `ha/zgs_two_single.xml`, `ha/zgs_discovery.xml` | https://github.com/home-assistant/core/tree/8e8ef65daee98bf30287f4e28d76456a766cfe5d/tests/components/sonos/fixtures | Apache-2.0 (`licenses/home-assistant-APACHE-2.0.md`) | `GetZoneGroupState` payloads: 1 group of 2, two singles, 1 single. Full real member attribute set incl. `SWGen`, `SoftwareVersion`, `BootSeq`, `SSLPort` |
| `ha/av_transport.json` | same | Apache-2.0 | `GetTransportInfo/GetPositionInfo/GetMediaInfo` of a group **member**: `x-rincon:RINCON_...` as track and transport URI, state PLAYING |
| `ha/sonos_queue.json` | same | Apache-2.0 | `Browse Q:0` items: ids `Q:0/<n>`, parent `Q:0`, `original_track_number` |
| `soco/zonegroupstate_docstring_payload.xml` | https://github.com/SoCo/SoCo/blob/3284e5847ab7097f3cbfcc765ddf88ff72df823a/soco/zonegroupstate.py (docstring) | MIT (`licenses/soco-MIT.rst`) | household with an `Invisible="1"` zone bridge and a 2-room group |
| `soco/test_zonegroupstate_payload.xml` | https://github.com/SoCo/SoCo/blob/3284e5847ab7097f3cbfcc765ddf88ff72df823a/tests/test_zonegroupstate.py (`ZGS_PAYLOAD`) | MIT | minimal single-room payload (`ZoneGroups` root, no `ZoneGroupState` wrapper) |
| `svrooij/documentation.json` | https://github.com/svrooij/sonos-api-docs/blob/ece20b10b007af68df6f10087f855b5d13773720/docs/documentation.json | MIT (`licenses/svrooij-sonos-api-docs-MIT.txt`) | services, actions, params, per-service error codes and per-action `remarks` (non-coordinator behaviour, 804, `Seek` track numbers start at 1) |

Also read (not copied): svrooij `docs/services/queue.md` (the `Queue` service URN/paths used in the emulator's description). SoCo
`discovery.py` (SSDP headers) was read in the research phase (`research/multiroom-and-sonos.md` B1), not copied here.
Fixture UUIDs such as `RINCON_test_10.10.10.1` are HA test placeholders, not real device ids. S1 detection: the ZGS
`SWGen` attribute is the only generation field present in public real-device data (S2 = `2`); a description's `displayVersion`
or `softwareVersion` is not in any fixture.

## Behaviour table (the emulator tags every behaviour)

| Behaviour | Tag | Evidence / variant |
|---|---|---|
| Member `GetTransportInfo` is always PLAYING; `x-rincon:<bare id>` as AVTransportURI/TrackURI, Track 1, 1 track | captured | `ha/av_transport.json`, svrooij remark |
| Non-coordinator faults: Seek 701, SetPlayMode 712, SetCrossfadeMode 800 | captured | svrooij remarks |
| Non-coordinator `GroupRenderingControl` calls fault 701 (the service's only documented error); `SetPlayMode` 712 until CurrentURI is the speaker's own queue; `SetCrossfadeMode` 800 on non-queue content; member `CurrentSpeed` `NOT_IMPLEMENTED`, member actions `Stop, Play` | captured | svrooij `documentation.json`, `ha/av_transport.json` |
| `EnqueueAsNext` honoured only in SHUFFLE play modes | inferred | SoCo `add_uri_to_queue` docstring (not copied) |
| `ZoneGroupState` double-escaped; replay rewrites every Location per element (HA `zgs_group.xml` shares one Location between two rooms) | inferred | `--variant zgs-escape=double`, `--replay` |
| Non-coordinator Play/Pause/Next/Add/Remove/SetAVTransportURI(non x-rincon): code | inferred | `--variant member-fault=800\|701\|712` |
| `RemoveAllTracksFromQueue` on an empty queue: 804 | captured | svrooij remark |
| ZGS shape: `ZoneGroup Coordinator/ID`, `ZoneGroupMember` attributes, `Invisible`, `ChannelMapSet`, `HTSatChanMapSet`, `VanishedDevices` | captured | HA + SoCo payloads and comments |
| Sub as nested `Satellite` element (vs a flat invisible member) | inferred | `--variant satellite=nested\|flat` |
| `GetZoneGroupState` fault 501 on large households | inferred (plan decision 1) | `POST /emu/zgs_501` |
| `Browse Q:0` item ids/parent | captured | `ha/sonos_queue.json` |
| `AddURIToQueue` Desired 0 = end, 1 = first; reply fields | captured | svrooij |
| UpdateID checked on queue edits (fault 701 on a stale non-zero id) | inferred | `--variant updateid=ignored\|enforced` |
| Removing items before the playing one keeps playback, renumbers `Track` | inferred | `--variant head-trim=allowed\|refused` |
| Queue and position follow `DelegateGroupCoordinationTo` / coordinator leaving | inferred | `--variant delegate-queue=follows\|stays` |
| Strict HTTP fetch: no Content-Length, >48 kHz FLAC, FLAC bit depth (>24; >16 on S1), Opus refuse; silent STOPPED | inferred (limits from Sonos docs, refusal behaviour guessed) | log `refusal` |
| Content-Length that exceeds the real body: refuse (exact) or accept (lenient) | inferred | `--variant length=lenient\|exact` |
| Queue flips at body EOF, not at DIDL duration; radio endless, exempt from length rules | inferred | `flip` log |
| `SetAVTransportURI(http url)` leaves the queue intact | inferred (Sonos staff statement, secondary) | |
| UPnP disabled answers 403 on description and control | captured (HA docs) | `POST /emu/upnp_off` |
| Group volume scales members proportionally from `SnapshotGroupVolume` | inferred | |
| Radio cannot Pause (701), Next past the last item 711, `SetNextAVTransportURI` accepted and ignored | inferred | |
| DIDL must be XML after one unescape (402 otherwise); `x-rincon:uuid:...` and `x-rincon-queue:...#N` (N>0 or foreign id) refused (701) | inferred | |

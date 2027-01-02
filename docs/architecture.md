# Navis Architecture Documentation

## Provider Organization

Providers in Navis follow a feature-first organization pattern to improve maintainability and reduce coupling.

### Global Infrastructure Providers

Located in `lib/src/providers/app_providers.dart`:

- **Database & Storage**
  - `navisDatabaseProvider` - Singleton NavisDatabase instance
  - `settingsRepositoryProvider` - Settings persistence
  - `appSettingsProvider` - Reactive settings stream
  - `integrationPolicyProvider` - The external-integration policy (see
    "External integration policy"); denies everything until settings load
  - `updateProvider` selects only settings loading, updates service enablement
    and the automatic-check switch. Unrelated settings or integration changes
    do not repeat update checks.

- **Network & Connectivity**
  - `connectivityProvider` - Network connectivity state
  - `networkTypeProvider` - Resolved network type (wifi/cellular/other/offline)
  - `syncNetworkPolicyProvider` - Metering-aware sync policy (background vs
  interactive vs hard probe eligibility)

- **Android background sync**
  - The shell's battery tip remembers Later and sheet dismissal for 14 days in
    `battery_tip_snoozed_at.txt` in application support, using the same
    device-local file pattern as the changelog marker. Open Settings does not
    snooze the tip; no database schema change is needed.
  - `androidBackgroundSyncReconcilerProvider` owns native WorkManager
    scheduling reconciliation and constructs its scheduler directly; sync domain
    logic remains in the library planner/coordinator.
  - Foreground and worker staleness use the same configured interval minus
    a 5% tolerance clamped to 10–120 seconds; manual-only uses 24 hours.
    Worker terminal status records duration, including cancellation and
    bootstrap failures.
  - `navisBackgroundSyncEntrypoint` is a retained, UI-free headless Dart
    entrypoint. It loads the active encrypted credentials and builds only the
    database/API/sync pipeline through `LibrarySyncExecutionBootstrap`, the
    same production bootstrap used by foreground sync. It validates the
    opaque native profile key before any request and holds the same durable
    execution lease as foreground catalog work, so a late worker cannot run a
    replaced account or overlap a visible sync. The foreground app preempts a
    live worker lease and continues its committed progress (see the sync
    ownership and hand-off paragraph under the execution lease).
    `FlutterEngineBackgroundSyncSession` disables the embedding's automatic
    generated plugin registration and uses the allowlist next to the worker:
    `JniPlugin` and `JniFlutterPlugin` for path_provider's application context,
    `FlutterSecureStoragePlugin` for credentials, and `ConnectivityPlugin` for
    network policy. Drift/sqlite3 and HTTP use FFI/Dart. Native metering and
    `NavisAudioServiceProbe` observe policy through the existing app channels;
    the worker never registers audio_service, just_audio, audio_session,
    notifications, or other playback/media plugins. Attaching audio_service
    to a short-lived worker would share its static media-browser connection
    and handler callbacks with the foreground playback engine.
  - Its `BackgroundSyncPolicyTracker` observes connectivity changes and
    refreshes native metering and audio-session activity every two seconds during
    the pass. The coordinator and engine consume that current policy at their
    existing eligibility gates, so a metered transition defers later broad
    work instead of retaining startup
    Wi-Fi policy.
  - If engine bootstrap fails before Dart can update the database, the worker
    writes a bounded native fallback outcome under its opaque profile key. The
    next foreground reconciliation imports it once into `library_sync_state`;
    raw errors and profile identities never cross that boundary.
  - Android scheduler state is durable and redacted: opaque work identifiers,
    state, attempts, timing, and bounded terminal categories only. Sync
    Settings presents this as requested eventual cadence, never a guaranteed
    next OS execution time. Native schedule, catch-up, and cancellation calls
    resolve only after their WorkManager `Operation` is acknowledged; an
    acknowledgement failure records `platformFailure` without replacing a
    known-good cadence or work ID. Manual-only cancellation clears its
    persisted cadence only after that acknowledgement, while relevant
    enablement/policy changes enqueue one `KEEP` catch-up request.
  - `subsonicApiProvider` - Configured Subsonic API client

- **Audio System**
  - `audioBootstrapControllerProvider` - Audio handler initialization state
  - `audioHandlerProvider` - Active audio handler instance
  - `audioHandlerStateProvider` - Audio handler state controller
  - `playbackSnapshotProvider` - Current playback state stream
  - `playerStateProvider` - Simplified playback state
  - Linux uses the app-owned `LinuxMprisBridge` over `dbus`; Windows uses
    `WindowsSmtcBridge` backed by the local `navis_windows_smtc` Rust/WinRT
    manual-SMTC adapter; Android, iOS, and macOS use `audio_service`
    (vendored in `third_party/audio_service`: the Darwin plugin republishes
    Now Playing while playing only when the system's extrapolated clock is
    more than 100 ms out, and sets the elapsed time before the paused
    state; see its `NAVIS_CHANGES.md`)
  - `AudioBootstrapController` owns one handler construction. Its five-second
    presentation deadline exposes slow-start recovery but never retires the
    pending session future or starts a competing handler. Completed failures
    can retry after three seconds. Native audio_service configure has a bounded
    five-second wait and retains its single process-wide initialization; a
    permanently pending configure requires a process restart. Explicit session
    teardown fences and disposes late results before a successor construction.
    No native plugin rebind is performed.
  - Handler readiness includes local volume and audio-session initialization
    after construction and binding. A stall keeps the five-second bootstrap
    deadline and Restart Navis recovery reachable; completed local failures
    dispose the handler and retry silently. Readiness excludes saved-queue
    restoration and network source preparation. Saved queue metadata, occurrence order,
    shuffle/repeat, selected index and position restore asynchronously through
    the existing queue lane, and publish immediately to the mini player and
    media session. Play, seek, navigation, queue edits or explicit media-session
    Prepare materialize sources through the existing download → rolling cache
    → stream resolver. Cache maintenance runs before source preparation, outside
    startup readiness; generation checks keep late restoration from replacing
    newer commands. Queue replacement, clear and radio admission discard lazy
    restore state, and first Play checks transport/queue ownership before any
    fallback replacement. Previous uses the saved logical position until the
    native source is ready, restarting at zero past three seconds. Snapshot
    publication preserves active radio media-session metadata.
    An unavailable saved source retains the existing explicit
    Play fallback to recent/liked music.
  - There is no startup splash and audio bootstrap never gates the UI: the app
    opens straight to the router. `_StartupSessionHold` (`app.dart`) is a
    plain `scaffoldBackgroundColor` cover that paints only while the session
    phase is not unauthenticated AND the router is still on `/login` (the
    router starts there until the session and first-run data resolve, and
    `LoginScreen` has no loading branch). It latches off for the process once
    the router leaves `/login` or the phase first resolves to unauthenticated,
    so a sign-in from a signed-out cold start never paints it. Five seconds
    after it appears (stuck credentials stay `loading`), a static-logo
    recovery panel offers Restart Navis (Retry off Android), Copy details and
    the two sign-out actions, with an inline confirmation for the wipe; there
    is no cache reset there. `NavisApp.onAppReady` fires once, post-frame, when
    the hold is gone and bootstrap is ready; it is the only producer of the
    diagnostics `appReady`. The playback recovery sheet offers Restart Navis
    (Android only) and Copy Details (the sheet stays open and shows the
    AppNotice), plus the cache reset.
    Android restart uses MainActivity's device channel to launch a
    NEW_TASK|CLEAR_TASK activity and kill the old process. The same
    PlaybackRecoveryService owns clipboard copying; About's version row exposes
    it through a hidden long-press and the existing AppNotice confirmation.
    A play, add, play-next or radio tap that arrives while the handler is still
    initializing waits for the bootstrap attempt (at most its five-second
    deadline, via `AudioBootstrapController.settled`) instead of failing; past
    the deadline or after a failure it opens the recovery sheet (radio shows
    its error notice). Queue edits keep the synchronous guard.
  - Android Auto can invoke Dart before `MainActivity` exists. Navis creates
    the provider container and starts audio bootstrap immediately, while
    `AndroidUiBootstrapGate` defers `SystemChrome`, notification, diagnostics
    UI, and `runApp` work until the first Android `resumed` lifecycle state.

- **Android Auto phone projection**
  - The app-owned `com.ryanheise.audioservice.NavisAudioService` subclass is the
    exported native `MediaBrowserService`. Narrow app-owned redirects route the
    plugin's explicit base-service binding and foreground start to it. The plugin
    still delegates browse requests to the shared `NavisAudioHandler`.
  - `AutoMediaTreeService` builds the local database-backed browse tree. Its
    four root tabs are Liked, Recent, Playlists, and Library, built on each
    browse from the stored layout (below). Collection projections cap browse lists and liked songs
    at 500 items; album and playlist tracks remain uncapped. Liked exposes
    quick-play actions plus liked songs/albums; Library contains Downloads
    when available, followed by Albums and Artists.
  - **Tabs and rows (schema 142).** Settings > Interface > Android Auto
    (`AndroidAutoSettingsScreen`, Android outside the desktop runtime) orders
    the tabs and hides tabs and fixed rows. `AndroidAutoLayout` owns the ids
    and the sanitiser for `app_settings.android_auto_layout`
    (`from141To142`; JSON `tabs` and `hidden`, null is the default): unknown
    ids are skipped, missing tabs appended, a group with everything hidden or
    broken JSON reads as not hidden. The last tab and the last row of a tab
    are locked. The tree reads the row from the DAO on each browse (Android
    Auto can start the app cold) and falls back to the default on a failed
    read; a tab whose remaining rows have nothing to show returns an empty
    item. Hiding only changes browsing: media ids still resolve and play.
    `AndroidAutoBrowseNotifier.followLayout` refreshes the root, Liked, Recent
    and Library when the stored value changes.
  - Song browse IDs are opaque and retain album, playlist, liked, recent,
    or download context. `NavisAudioHandler` uses that context to build the
    expected collection queue while keeping raw Subsonic IDs in playback and
    persisted queues.
  - Search merges server and local artists/albums/songs, prioritizes exact
    matches first, times out server work after eight seconds, and falls back
    to local results. Saved playlists (`playlistListProvider`, Drift) and
    radio stations (device stations from `localRadioStationsProvider`, then
    server stations from `radioStationsProvider`) are matched in memory by
    `searchCollectionMatchesProvider` with `searchRelevanceTier`, outside
    `SearchResult3`. They appear as Playlists and Radio sections and filters
    only when the query matches them. The `playlists` and `radio` filters make
    no `search3` call.
  - The Search screen keeps the previous query's results (and one thin
    progress bar) on screen while the next one loads; the shimmer shows only
    when the session has no results yet. Phones put the field and chips at the
    bottom with recents and results above; tablets and desktop share a
    1200 dp measure and list results in three columns (Songs, Albums +
    Playlists, Artists + Genres + Radio) from 1000 dp of content width unless
    a filter or Show All expands a section. Recent searches are device-only
    rows in `recent_searches` (newest 20, case-insensitive dedupe in
    `HistoryDao.saveSearchQuery`); Clear and the per-row remove button use
    `clearRecentSearches` / `removeRecentSearch` and never touch play history.
  - The desktop quick search (Ctrl/Cmd+F, `app_shell_quick_search_overlay.dart`)
    is a 640 dp card 120 dp from the top over a scrim; it fades in and rises
    12 px over `MotionPolicy.surface` (no rise under Reduce Motion). Typing
    previews at most five rows from the local library only
    (`quickSearchPreviewProvider`, 150 ms debounce), in the Search tab's order,
    through the same `searchLocalLibrary`, `searchLocalGenres` and
    `matchSearchCollections` functions the Search tab uses. The preview never
    reads or writes `searchQueryProvider` or `searchFilterProvider`: only
    Enter (no arrow pressed) submits to the Search tab, saves the query and
    sets the filter. Down/Up move the highlight; Enter on a row reached that way,
    or a click, does what the same row does in the Search tab and closes the
    overlay. Esc and a click outside close it and return focus to the node
    that had it before; Esc and the arrows are left to an IME while it
    composes (`desktopFocusedTextInputClearsOnEscape` also covers the shell's
    global Escape handler). Logs carry only the query length.
  - `AndroidAutoBrowseNotifier` owns non-null child-change streams for the
    root, recent, and system-recent parents. This replaces deprecated static
    `notifyChildrenChanged` calls whose null options are rejected by AndroidX.
  - `navisNotificationControls` appends three custom actions, `toggleLike`,
    `cycleRepeatMode` and `toggleShuffle` (state in icon and label), for queue
    playback only (not radio or idle). They sit on the shared `MediaSession`, so the
    API 33+ media notification shows the first two (Like, Repeat) in its spare slots;
    shuffle stays reachable from Android Auto. The heart is filled when liked, an
    outline when not, and a faint outline ("Can't like this track", a no-op) for remote
    copies, decided by the `likeable` extra (same rule as `StarSyncDao.toggleSongStarred`).
    The compact view stays prev/play/next.
  - `tool/android_auto_cold_start_diagnostics.sh` validates the service-first
    contract from an external MediaBrowser client on a phone emulator before
    the physical-phone DHU projection smoke test.
  - See `docs/platforms/android-auto-testing.md` for DHU validation and
    `docs/platforms/android-auto-real-car-testing.md` for trusted-store real-car checks.

- **Cache Management**
  - `rollingCacheManagerProvider` - Rolling cache manager
  - `rollingCacheBudgetBytesProvider` - Live cache size budget read for every
    cache write
  - `rollingCacheActivityProvider` - Active single-pass cache write and
    optional progress before completed-file registration
  - `rollingCacheStatsProvider` - Cache statistics
  - `permanentCacheStatsProvider` - Permanent cache statistics
  - `cachedSongIdsProvider` - Set of cached song IDs

### Feature-Specific Providers

#### Player Feature (`lib/src/features/player/presentation/`)

**queue_provider.dart**:
- `queueProvider` - Current play queue controller
- `reorderQueueProvider` - Reorder queue items

`QueueController.reorder` shows a drop at once: it sets the moved order as
`_pendingOrder` before awaiting the handler, whose snapshot arrives only after
the native move returns. `build()` keeps returning that order while moves are
in flight (`_reordersInFlight`) and the published queue holds the same songs;
when the last move ends, success or failure, the list returns to the handler's
order. `queuePlayingIndex` follows the playing row into the shown order by its
`queueRowKey`, so the highlight stays on the dropped row meanwhile (exact for
unique songs; a move that reorders the copies of a duplicated song can mark
another copy until the handler publishes). `playFromIndex` during that window
waits for the moves (`_reordersIdle`), then plays the tapped row's
`queueRowKey` in the handler's order, or nothing if the queue was replaced. The queue
sheet and screen turn Flutter's default drag handles off everywhere, where
`QueueTrackRow` draws its own. Rows reorder only from that grip, never by a
long press on the row. Desktop grips drag at once; touch grips are 48 dp and
drag after a 170 ms hold (`_HoldDragStartListener`), so a flick that begins on
one scrolls the list and a sideways flick does not swipe the row away.

`QueueController.removeForUndo` removes a row through a serial lane
(`_removalTail`, like `_recommendationCommitTail`), so rapid swipes run one at
a time. At its turn it re-reads the queue; a row that no longer holds the
song id (an earlier removal shifted it) is found again by the song id when that
song occurs exactly once, and nothing is removed for a song with no copy or
several copies (so a rapid swipe of a duplicated song can still bounce back).
It then waits (2 s at most) until the queue shows the change and returns a
`QueueRemoval` (index, successor id, selection epoch,
queue after, only-row flag). Null means nothing was removed (stale row or a
reported failure); if the handler removed the row but the queue did not show it
in time, the removal is still returned with the queue as it reads then, so the
caller shows Undo and the content guard covers the lag. `undoRemoval` runs on
the same lane, so an Undo never overtakes a later removal. It re-inserts
through `QueueBatchEditor.insertQueueRuns` (never the appending `insertRuns`
fallback), at the old index if the queue is unchanged, else before the song
that followed the removed one, else at the clamped old index. It does nothing
after the queue was replaced or cleared (`ownsSelection(epoch)`, checked again
after the database read), for a handler without batched edits, and for the only
row (there is no queue to insert into). A song with no playable source is
reported through the playback action error path, as is a missing handler (Undo
never rejects its future). Both guards read the published queue, not the
handler's: an edit still in the handler's queue lane can shift indices
(accepted; a handler-side `removeAt(index, expectedId)` is the upgrade path).
An Android Auto or media-session replacement does not bump the epoch; the
content guard limits the damage.

**queue_track_row.dart** (touch row layout): off desktop (`desktopRuntime` false) a
`QueueTrackRow` uses the phone song-row typography: a two-line `MarqueeText`
title (`active: false`, bodyMedium w600, primary when selected) over a bodySmall
artist line, both in the `ListTile` title slot (a `ListTile` subtitle is placed
by fixed baselines and ignores `minTileHeight` once the text is tall), with
12 dp / 4 dp directional insets and `minTileHeight` from
`trackRowReservedHeight`, so short and long titles give equally tall rows at
any text scale; a disabled row dims both lines. Desktop and the loading, unknown
and error rows keep the plain `ListTile`. The Up Next panel's rows override the
insets (`contentPadding`) with the header's: 24 dp start, and an end inset that
puts the duration on the Queue chevron icon's right edge.

**queue_track_row.dart** (swipe to remove): a normal `QueueTrackRow` is a
`Dismissible` in the end-to-start direction only (a left swipe in LTR, directional
in RTL). It commits at 45% of the row width or on any fling in that direction,
even one that ends below 45%; a slower release below 45% springs back. The
revealed background shows "Remove from Queue" (two lines at most) and a
trash icon on the neutral surface, turning `errorContainer` with the filled icon
once the commit point is passed (the same point as the `thresholdOn` click).
With Reduce Motion the row neither slides nor collapses (`movementDuration` zero,
`resizeDuration` null) and the colour change is instant. On commit the row
plays `reject`, hides itself (`SizedBox.shrink`, which a dismissed `Dismissible`
must do), releases the sheet's swipe lock and awaits
`removeQueueRowWithUndo`, which calls `QueueController.removeForUndo` (it
completes once the published queue changed, so a duplicate song's surviving row
never inherits the hidden state) and shows "Removed “title”" for 5 s with an
Undo action. A refused or failed removal (stale row, reported error) shows the
row again after one frame (a refused removal answers before any frame, and a
dismissed `Dismissible` must leave the tree for one built frame first); an
exception from the removal is caught there too. The notice has no Undo for the
only row, for a
handler that is not a `QueueBatchEditor`, or while an error notice is up (the
notice controller drops info notices then); a newer removal replaces the notice,
so only the last removal can be undone. Undo holds only the `QueueController`
and the notice controller, so it works after the Queue sheet closed. The same
removal path serves the screen-reader custom action "Remove from Queue" (absent
while a logical queue is still loading) and the desktop trash button; phone
rows have no trash button. Error rows (`song` lookup failed) keep theirs. The
notice needs an `AppNoticeScope` above the list: the phone sheet has one, but
the full-screen desktop `QueueScreen` (mini-player route on the root navigator)
has none, so there a removal shows no notice and no Undo.

**queue_sheet.dart** bottom bar: on the portrait phone sheet only, Shuffle,
Save as Playlist and Clear sit in a labelled bar under the list (icon buttons
when the labels do not fit the text scale), padded by 12 plus the bottom
system inset: the larger of the view padding, the system gesture inset and a
24 dp Android floor, read from `View.of(context)` because the shell strips
MediaQuery padding above the overlay. Tablet, desktop, side panel and phone
landscape hosts keep these actions in the header; the tablet shell sheet adds
the inset to the list's 80 px end padding.

**queue_current_row_centering.dart**: `QueueSheet` (phone overlay, compact-wide
overlay, embedded and wide Now Playing panels) and `QueueScreen` wrap their
list in `QueueCurrentRowCentering`, which once per open jumps (no animation,
so reduced motion needs no case) to the playing row: an estimate from the
measured row extent, then `Scrollable.ensureVisible(alignment: 0.5)` on the
real `QueueTrackRow`, repeated for a few frames while lazily built rows
resolve and change height. `queueCurrentIndex` supplies the logical index and
is null for radio, an unknown index or a queue still being replaced, which
means no scroll. Offsets clamp at the list ends, so short queues do not move.
The widget stops at the first user scroll and never re-centres on track
changes or rebuilds. Because the list now opens scrolled, the phone overlay
(`app_shell_queue_overlay.dart`) lets a downward drag that starts outside the
list (header, drag handle) move the sheet even when the list is not at the top.

**providers/app_providers.dart** (player state):
- `lyricsProvider` - Lyrics for a song
- `playerStateProvider` - Playback state

**A local file that does not open (Linux and Windows).** A download or cache
file that is missing or does not open streams instead: libmpv waits in its
`on_load_fail` hook while the handler names that song's stream (see
`third_party/just_audio_media_kit/NAVIS_CHANGES.md`). Without a stream (offline,
server error or no answer, song gone from the server) playback passes over to
the next song, stays paused if it was paused, starts again at the top under
Repeat All, and stops after the usual limit of automatic skips in a row. A
missing file that starts a new queue is an ordinary stream from the start: when
the server refuses it or cannot be reached, playback stops there. A file that opens and
breaks off later is not covered. The queue and the saved place stay, and the
file and its cache or download row are never deleted. While the file's size and
modified time stay the same, a transcoded seek or recovery at an offset asks the
server for that offset instead of going back to the file; this is remembered
until the app closes. macOS and phones do not use the hook: the player's error
is reported as for any song.

#### Library Feature (`lib/src/features/library/presentation/`)

**library_sync_provider.dart**:
- `librarySyncEngineProvider` - Sync engine instance
- `librarySyncControllerProvider` - Sync state and controls
- `syncStaleAfterForInterval` - Shared foreground/worker staleness function
- `library_sync_operation_ledger` retains the last 50 safe aggregate catalog
  promotions and confirmed starred-absence removals per server. The entry is
  committed with the mutation and contains only reason, timestamp and
  before/after/removal counts. Diagnostics may expose this redacted evidence;
  no entity IDs, titles, URLs, filesystem paths, or credentials are stored.
  Sync Settings streams the ledger and presents the latest operation that
  actually removed local rows, rather than the merely latest sync, so a
  following no-op check does not hide the cause of a visible disappearance.
- Automatic catalog checks use the per-server durable
  `library_sync_state.next_automatic_check_at` deadline. The controller owns
  one foreground one-shot timer that re-arms from that value; startup,
  reconnect, resume, and UI reconstruction only ask whether the deadline is
  due. They do not create independent periodic schedules. Manual checks and
  repairs bypass this automatic deadline. A stored deadline further ahead than
  the chosen interval (a clock set back) is shortened to one interval from now,
  once the settings have loaded. Engine progress and results never
  carry it: one controller helper persists schedule changes and updates
  session-matching status; the controller keeps it on progress frames and,
  after every catalog run, reloads both `next_automatic_check_at` and the failure
  cooldown (`next_eligible_at`) from the persisted row, so status shows the
  deadlines the timer and circuit will use. A check that stops at its time,
  entity, page, request, or byte budget is a successful bounded check: its
  continuation stays queued without a cooldown, the failure circuit closes,
  and the remainder resumes on the next schedule trigger (startup, resume,
  reconnect, or the automatic deadline).
- Durable sync work uses terminal `completed`, `cancelled`, `failed`, and
  `awaitingConfirmation` states. The next app lifecycle event must not revive
  a cancelled operation immediately. A new compatible user action, changed
  evidence version, or a later due catalog observation after the configured
  interval can start new work; identical auxiliary evidence remains cancelled.
  Controller and coordinator queues also capture a cancellation generation:
  cancelling an active check invalidates a stronger repair waiting behind it.
  That waiting command cannot start after cancellation; a later explicit command
  is admitted as new intent. Only still-queued durable work is marked cancelled.
- Schema 43 (Navis 1.0.0) is the supported upgrade floor. Older test-era
  databases drop all user tables, indexes, views, and triggers with foreign
  keys disabled, then run the same creation and defaults as a fresh install.
  Schema 43 and later preserve data through an ordered migration-step table.
  The steps, index creation, settings defaults and `user_version` commit in
  one transaction, so a failure or lock timeout part-way leaves the previous
  schema and data intact and a reopen reruns the whole upgrade from the same
  version. This matters for the v75→76 playlist-membership copy and the v46
  scrobble-queue rebuild, which cannot be re-entered after a partial run.
- Schema v71 adds redacted sync diagnostics history alongside the durable
  `library_sync_work` queue: `library_sync_run_request`,
  `library_sync_run_attempt`, and `library_sync_run_outcome`. Schema v93
  drops the write-only `library_sync_provider_profile` and
  `library_sync_repair_session` observations; operational provider/candidate
  state remains in `library_sync_state`; the mobile-data grant stays in memory.
  The immutable `LibrarySyncRequest` carries origin, intent, target, and an
  ephemeral metered grant. The scheduler resolves it into immutable
  `SyncExecutionPlan` endpoint/page/hydration/byte/concurrency limits before
  dispatch. History records the contract version and target-derived intent;
  the legacy grant, priority, target identifier, and resumption columns remain
  neutral. Consent is never restored from a history row or durable work.
  Starting an attempt marks any other running attempt of that request
  recovered, because only the lease holder runs a request.
  Terminal history retains only enums, aggregate counts, and timestamps for
  90 days; a target key is cleared on completion,
  so neither diagnostics nor Settings history retains IDs, titles, URLs,
  credentials, or filesystem paths.
  Pre-v71 work is no longer imported into typed run history. Startup still
  resumes interrupted work and typed attempts independently; the persisted
  legacy origin/reason enum indices and planner-version column remain stable.
- Schema v77 adds nullable, versioned attempt telemetry. Existing attempts retain
  unknown (`null`) evidence. The coordinator checkpoints safe counters and a
  bounded phase/transport timeline every five seconds, on phase changes, and at
  completion through the owning execution's SQL fence. Checkpoints coalesce and
  run outside nested delegate transactions; telemetry failure cannot fail a
  catalog publication. At most 32 phases and 128 transport attempts are retained,
  with omission counts and complete aggregate request/retry/byte/outcome counters.
  Preparing a new controller request clears the preceding attempt identity and
  request counters until the coordinator supplies the new correlation.
  Detail is pruned after seven days during normal terminal-run maintenance;
  aggregate outcomes retain the existing 90-day policy. Cleanup is opportunistic,
  not a guaranteed wall-clock deletion deadline. Request/attempt IDs correlate
  status and reports without including account IDs, entity IDs, URLs, parameters,
  media titles, response bodies or error messages. Routine status/history reads
  exclude the potentially larger telemetry JSON.
  `captureComplete` only means the recorder finished; the attempt row and terminal
  outcome remain authoritative, since process death can occur before terminal
  persistence. Recovered attempts retain their last checkpoint. Transport
  `envelopeAccepted` means protocol parsing succeeded, not that subsequent
  snapshot validation or database publication succeeded. Bytes are observed body
  bytes (with serialized-response fallback), not total network wire usage.
- Schema v78 stores `library_sync_state.initial_catalog_usable_at` separately
  from full-sync timestamps. A validated, promoted first catalog may be usable
  while isolated incomplete album details remain pending; the timestamp is
  written only after the full-screen controller verifies that outcome.
  Sync Settings uses this first usable-catalog date only when no later catalog
  update, sync-state timestamp, or server-config sync timestamp exists.
- `requiredLibrarySyncModelVersionProvider` - One-time sync model `57` repair
  gate. It rebuilds the complete server newest feed after the v73 external-row
  repair so persisted libraries receive authoritative Recently Added ranks.
  The repair waits for an unmetered connection, does not remove downloads, and
  a promoted catalog satisfies the gate even when unavailable albums remain
  queued for targeted hydration.
- Fresh catalog candidates clear abandoned page checkpoints for the reused
  generation. Promotion validates checkpoint-to-row counts and refuses an
  empty album candidate when the artist snapshot reports albums, preserving
  the committed catalog instead of applying an incomplete replacement.
- A catalog page checkpoint (version 3) counts only the albums that page added
  to the candidate, written in the same transaction as those rows. A server
  list that shifts while Navis pages it (an album added mid-repair, or ties in
  name order) repeats the boundary album on the next page; counting it twice
  made every resume of that generation fail the count check for up to 24
  hours. Version-2 generations are never resumed. The complete newest-rank
  scan likewise keeps an album's first rank when it reappears, and fails only
  when a page repeats exactly or adds no new album (a server ignoring the
  offset or looping).
- Candidate apply queries chunk large song-ID sets below SQLite's variable
  limit. A rolled-back `applying` generation remains resumable, allowing a
  corrected retry to reuse its fully hydrated candidate. Promotion completes
  the durable broad work item in the same transaction, so a restart cannot
  repeat the catalog scan while independent auxiliary hydration is unfinished.
- Schema v140 (`from139To140`) adds `parent_moves` and `albums.max_song_count`.
  When a server song write (`upsertSongs`, album reconciliation) moves a song
  off a liked or rated album or artist, or one with a queued like or rating,
  the same transaction records `(parent_type, old_id, song_id, target_id)`. A
  song removed or detached from such a parent (`retainOrRemoveServerSongs`, so
  every caller) is recorded first, with an empty `target_id`: it left, where to
  is unknown. A sync can list the rest of an album batches before the album the
  other songs went to, so this is the only trace of them. A later move updates
  the target, a return removes the row, remapping the old id forgets it, and
  both sign-out modes clear the table. An empty target is never a destination:
  the row only counts towards the old album's size, as not moved.
  `settled` (default false) marks rows that are asleep: those with an empty
  target, and album rows whose old album still listed songs, on a relink check
  or a later listing, since that may be half of a retag. A parent whose rows are
  all settled is not read at all (`idx_parent_moves_awake`): never asked about.
  A song that leaves wakes it (a song already on the new
  target was only re-pointed by a remap and does not, unless its row had no
  target yet), and then all its rows count.
  `max_song_count` is the largest song count ever stored for the album id,
  liked or not, so a like set after most songs left is still compared with the
  whole album. Every write of `song_count` calls `raiseMaxSongCounts`; a test
  fails when a new write to `albums` appears.
  Every successful run relinks from it, a promotion included; see
  "Album/artist relinking" (#1454, #1477).
- Schema-v57 promotion first classifies hidden candidate rows in resumable,
  adaptive keyset pages. The atomic visibility transaction then writes only
  inserted or changed rows once, streams unseen-song anti-joins, applies an
  indexed provisional-song identity plan, and defers cache-file unlinking
  until after commit, including files that lose a song identity remap inside
  the transaction (`SongIdentityReconciler.deferredFileDeletions`), so a
  rolled-back promotion never leaves restored rows pointing at deleted files.
  Explicit relinks from recovery review and targeted hydration delete after
  their own commit, a queue or menu relink right after the remap's. Every such
  delete goes through `LibraryDao.cleanupRemovedCacheFiles`, which looks at
  the database as it is then: a file that another cache row or a download's
  finish journal names stays, compared as files (links, letter case), not as
  text. A file that by real path lies in the rolling cache stays for nothing
  else. Any other file also stays when a row or journal cannot be looked at, or
  while a database repair waits to re-adopt downloads. Each look at a file has a
  five second limit, and after the first one that runs out only the rolling
  cache is still looked at. A missing file is left alone. A merge deletes a losing
  permanent file only in app storage (`mayForgetMissingDownload`), and never on
  iOS, where Files shows that folder. In a custom folder Navis cannot tell its
  own download from music the user added, so only the row goes and the file
  stays, unlisted and not counted. Unchanged catalogs therefore avoid metadata
  rewrites and large in-memory ID collections.
  An answer that leaves a like or a rating out says nothing about it, because
  Subsonic omits both `starred` and `userRating` in more than one case.
  `SnapshotWriteGuard` keeps the stored value, after the local journal and any
  queued action. Likes are removed only through `getStarred2`. There is no list
  of ratings, so a removal needs evidence: once an answer kind
  (`getAlbum/song`, `getAlbumListPage/album`, ...) has carried a rating above 0
  on this server (`libraryRatedAnswers` capability), a missing one there is
  read as 0. Without that evidence it stays "not said", also across a library
  reset: a server that omits ratings looks the same as one whose last rating
  was removed elsewhere, so the stored rating is kept.
  A song or album rating marks its row changed when it differs from the stored
  one (0 and no rating both mean unrated), so ratings made in another client
  arrive with the next snapshot or repair; a rating alone does not start one.
  Airsonic numbers albums, songs and folders separately and `setRating` reads the
  number as a song or folder. An album rating whose id is a plain number is
  therefore sent only when `getMusicDirectory` finds the album's own songs under
  that id (`AnnotationSyncDispatcher`); otherwise it stays on the device.
  Albums reused from the local catalog instead of being listed again keep their
  local song ratings.
- Native Drift access uses WAL plus two pooled readers. Candidate collection
  and classification stay on the writer while an interactive read can proceed
  alongside a long catalog read, without a second `NavisDatabase` or candidate
  visibility in reactive providers. `LibrarySyncDao.getOrCreateState` reads an
  existing state row outside a transaction so `/v1/sync/status` and other
  readers never queue behind a catalog apply (they see the state committed
  before it); only a missing row is created through the writer.
- Drift caches a failed open or migration on its executor for the life of the
  database. `NavisDatabase()` and `NavisDatabase.atPath` therefore open
  through a reopening executor inside the sync write fence
  (fence(reopening(lazy(native)))). When opening fails with `SQLITE_BUSY` or
  `SQLITE_LOCKED`, including when nested in drift's isolate errors, it closes
  that executor's connections and isolates and opens a fresh one, up to three
  attempts, each waiting up to the 5 s busy bound, 1 s and 2 s apart; concurrent queries share one open. It
  replaces the executor before the final rethrow, so the next query opens
  afresh instead of rethrowing a cached error. Other errors still surface
  unchanged, and the database file is never reset or deleted to recover.
  Failed and recovering attempts are recorded as bounded `databaseOpen`
  startup events.
- The busy wait is per connection: the app's is
  `NavisDatabase.defaultBusyLimit` (5 s), so startup and UI writes never wait
  longer. Android's background sync worker opens its own connection with
  `NavisDatabase.withBusyLimit` (30 s) so a long
  foreground write does not fail its pass. A lock timeout that still escapes
  (full sync or targeted hydration) is contention, not a sync failure. The
  engine reports it as `failed` with `failureCategory: 'databaseBusy'`, no
  error text and no banner, home ring, failure notification or "Failed"
  settings status (`LibrarySyncState.isSilentFailure`); the coordinator records
  `SyncSafeReason.databaseBusy`. For the first two consecutive failures it
  retries after one minute: the circuit and work row get that `notBefore`, the
  foreground controller arms the next automatic check at it (30 s floor, never
  past the normal interval), and the Android worker reports `transientFailure`
  so WorkManager retries. The foreground retry write is best-effort and re-arms the periodic timer. In manual-only mode (no interval) nothing would retry, so a busy failure is shown as an ordinary one. From the third failure on the returned state is an
  ordinary failure (`failureCategory: 'sync'`, generic error text) under the
  normal backoff, while the ledger keeps `databaseBusy`. A history row whose
  reason index this build lacks reads as `unknownFailure`.
  A lock timeout before the run starts (request bookkeeping or lease acquire) returns the same `leaseHeld` deferral with
  `failureCategory: 'databaseBusy'` and a one-minute `nextRetryAt`
  (`LibrarySyncState.needsBusyRetry`), so the controller arms the same quick
  retry; a real lease conflict keeps the lease-expiry schedule. A lease left by a
  killed app is no conflict: foreground tokens start with a process id, and a
  foreground run takes the lease over at once when that process has ended
  (`SyncLeaseProcess`: always on phones; on desktop each process locks its own
  byte of `<database>.sync-lock`, so two open windows leave each other alone). A lease release
  that hits a lock timeout is retried in the background (2, 5, 10 s) by owner
  token, so the retry is not blocked by our own stale lease. Once an attempt has
  begun, any error that escapes it closes the request and attempt as `failed`
  (`databaseBusy` for a lock timeout, `unknownFailure` otherwise) after the lease
  is released; the caller still gets the busy deferral, and a close that times
  out is retried with the same lease-release delays. An escaped run also requeues
  the work row it left `running`, under a freshly acquired lease after release;
  a cleanup that is busy or blocked by the lease is retried with the same delays
  (restart recovery remains the backstop).
- All transactional writes go through Drift's `transaction`, including DAO
  calls routed by `NavisDaoTransactions` to `attachedDatabase.transaction`.
  Drift >= 2.35.1 (#3867) hands a nested transaction's or savepoint's table
  updates to the enclosing transaction, so stream subscribers hear of them once,
  after the outermost commit; pooled WAL readers therefore never re-read old
  rows with no later invalidation. Nothing in Navis replays or collects
  announcements. A rolled-back transaction may still announce its tables
  (harmless re-read of unchanged rows). `customStatement` writers must call
  `notifyUpdates` for every table a stream may watch after their method's
  transaction succeeds, as `enqueueWork` does (identity remaps use
  `customUpdate(updates:)`); inside an
  outer transaction Drift defers these to its commit. Ordinary Drift writes and
  batches already announce their tables; raw SQL cannot be inferred.
  `transaction_stream_runtime_test` pins this behaviour on the real WAL
  executor so a Drift regression fails loudly.
- Linux, Windows and macOS profile diagnostics, and iOS simulator debug diagnostics
  (the gate is `diagnosticsBuildEnabled`; never release or on-device debug), use the
  bearer-authenticated loopback control plane. The Linux/macOS launcher is `tool/sync_diagnostics.sh`; Windows
  launchers must use the same clone-only, isolated database/cache contract.
  A desktop or iOS-simulator clone resolves all `path_provider` directories inside
  `NAVIS_SYNC_DIAGNOSTICS_ROOT`.
  API, isolates cloned database/cache paths for fault testing, and permits only
  non-fault-injected operations during backed-up primary certification. The
  read-only `POST /v1/search/source-audit` route runs the real `search3` path
  and accepts bounded song-page count/offset inputs so diagnostics can verify
  server pagination. It returns only result counts plus kind, ID, display
  label, classified source, raw API flag, local-index presence, and provisional
  state; it never exposes credentials, URLs, or stream paths.
  Authenticated `POST /v1/presentation/search` drives the production Search
  providers, navigates to `/search`, waits for the final local/API merge, and
  returns only ordered IDs, relevance tiers, and source classifications for
  runtime and screenshot validation. Its `filter` also accepts `playlists` and
  `radio`, and the response lists the matching `playlists` and `radio` as
  `{id, name}`.
- API, playback, download, and artwork response accounting captures the
  long-lived network usage meter directly. It must not read through a disposed
  provider `Ref` when connectivity rebuilds the Subsonic client mid-request.

**Library providers**:
- Artist, album, and song providers shared by Library presentation screens
  live in `lib/src/providers/app_providers.dart`.
- Route-local state and scroll/section coordination remain in the dedicated
  presentation providers beside their owning screens.

#### Auth Feature (`lib/src/features/auth/presentation/`)

**server_config_provider.dart**:
- `serverConfigProvider` - Server configuration controller
- `serverConfigStateProvider` - Server config state
- `serverConfigRepositoryProvider` - Config repository

**server_reachability_provider.dart**:
- `serverReachabilityControllerProvider` - Server reachability state;
  `retryNow()` backs the offline glyph's retry (see "Offline glyph")

Reachability ignores failures from a replaced API client and immediately probes
with the current client once. If that client is also replaced during the
follow-up, its failure is discarded and a quick retry is scheduled instead of
looping. `retryNow()` joins the whole check, including its replacement probe.
The first current-client failure at startup or after being online keeps the
state `checking`, without an offline notice, and schedules one retry after
three seconds (`reachabilityQuickRetryIntervalProvider`). A second consecutive
failure confirms `offline`; only then does `consecutiveFailureCount` start at
one and the existing 30-second periodic retry begin. With a second address,
nothing else may stand in for that confirmation: a transport failure or home
re-check reported while the failing check runs, and a home timer that fires
during the three-second wait, are served by the scheduled retry (a transport
failure during the wait is ignored, the state not being `online`). The
exception is a connectivity event while that first check runs: the check asked
the old network, so its failure confirms nothing and a new first try starts at
once. A retry or connectivity event after the failing check ended, and an
address or session change at any time, also check at once. Connectivity
notifications and manual retries preserve a confirmed outage and its retry
count until a successful ping resets them. Pending results from a retired
session or disposed controller are ignored.

`networkTypeProvider` reads the retained connectivity value during loading or
error, so a resume reconciliation with unchanged connectivity does not replace
`subsonicApiProvider`'s client. Before any connectivity value exists it uses
`NetworkType.other`: probes can run, while unknown transport cost remains
conservatively metered. On desktop an error instead of a first value (Linux
without NetworkManager) reads as `NetworkType.wifi` (#1631); an answer the
system cannot name stays `other`, since it can be a mobile modem. A real
`none`/empty connectivity result still resolves
to offline. A first resolved interface can still replace the initial client;
the reachability replacement check handles that startup transition.

**Switching between home and outside addresses.** With a second address the
controller checks the addresses, not the client: `probeServerAddress` (no
retry, 2 s/3 s home, 5 s/8 s outside, each capped by its receive window so a
black-holed host costs at most 3 s) through `serverAddressProbeProvider`.
Probes start together and the most preferred answer wins (home first, outside
first on cellular without VPN, where only outside is tried before home).
While online only the active address is probed; if it fails the other is
tried at once (failover ignores the dwell, no `checking`/offline, no notice).
While not online (startup, quick retry, 30 s retries) both race. Back to home
from outside is voluntary: it needs a due home re-check (a sticky flag set by
`retryNow`, i.e. connectivity changes, resume, banner Retry, saving an address;
by the 5-minute timer; or by the 15 s follow-up after a connectivity change),
a non-cellular-only link, and `serverAddressDwellProvider` (2 min) since the
last switch; a connectivity event that moves onto Wi-Fi or ethernet after that switch
skips the dwell, so joining the LAN returns home at once (#875); VPN or mobile
added beside Wi-Fi, and transport-failure flaps, still respect it. The 5-minute timer runs only while outside is active, only
foreground or while playing, and survives with no widget listeners. The
controller writes the role, then reads `subsonicApiProvider` so the client has
moved, and only then publishes `online` (playback recovery keys on its fresh
`lastCheckedAt`). A probe result is dropped when the session or the probed
address changed meanwhile (a new check is queued). `onTransportFailure` of the
active client triggers one check per 5 s (second address only), only while
online, and then races both addresses (the active one preferred inside the
dwell). A single address keeps the original ping-based path unchanged. The
connectivity listener runs its check in a microtask so `networkTypeProvider`
(derived from the same event) is current; each check logs one `Address check`
line (network, flags, per-role result, winner) and each switch one
`Address switch` line. A manual "Sync now" on outside + Wi-Fi with a home
address first runs `recheckHome(dwell: zero)`, capped by
`librarySyncHomeCheckCapProvider` (3 s), then syncs on whatever is active;
automatic syncs never wait for it.

A switch does not retire a running sync (#872). `librarySyncEngineProvider`
watches only `connectionIdentity` (a new engine for another server, account or
credentials), and `SubsonicLibrarySyncApi` reads the live client per request;
a connection failure after the client was swapped is retried once on the new
client (never after cancellation). Cancel tokens stay per request.

A LAN address may be someone else's network, so the primary address (`url`)
defines the server: its unauthenticated envelope's `type`, `serverVersion` and
`openSubsonic` (for a server that names neither type nor version, such as
Octo-Fiesta, its envelope `version` and `error` code and message instead, the
weak fingerprint; it tells software families apart, not a spoofer) are stored as `serverFingerprint` inside the server row's
`capabilities` JSON (no schema column) and refreshed on every successful probe
of the primary address. Once per session the startup sync also re-reads the
OpenSubsonic extensions and replaces only the stored `extensions` key (an
empty or failed answer keeps what is stored). At sign-in the ping decides: only
errors 40 and 41 or a lost connection fail the extensions call. A refused or
unreadable answer is "unknown" and a kept account keeps its stored list; only a
successful answer, empty or not, replaces it. The other address gets credentials only when its
unauthenticated envelope equals that fingerprint on every field; a
mismatch, or no stored fingerprint, makes it unreachable for the check (the
safe direction: stay on or fall back to the primary). Settings shows the
second address as "Could not confirm it is the same server" rather than "Not
reachable" when it was not contacted or showed another identity. Known limits: a
same-type, same-version server on a foreign network, and a deliberate
spoofer, still pass; a server upgraded while only the second address is
reachable is refused until the primary has been seen again.

The probe follows redirects of the primary address only (for example http to
https), as the normal client does. A second address that redirects is
unreachable: the redirect target was never compared with the fingerprint.
At sign-in with the outside address down, `home` is checked without a
fingerprint and may follow a redirect.

Two more known limits of the sign-in and Settings address flows. If the
outside address is unreachable at sign-in, it is saved unverified (no
fingerprint to compare), with the same trust as any typed sign-in URL. Sign-in
probes the identity (outside) address before the home address, sequentially by
design, so a slow or unreachable identity delays the home fallback by its
connect window.

Streaming is gated by `canStreamProvider` (`resolveCanStream`), not by `networkTypeProvider` alone:
a song may stream when the device reads connected or the server's last probe
was online, so a stale platform `none` cannot refuse songs the server can
serve. The diagnostics network override still wins, and metering still reads
`networkTypeProvider`. A successful probe while the device reads offline
re-reads connectivity once per offline stretch (`healStaleOfflineConnectivity`;
re-armed when the device reads connected), since the re-read itself re-probes. A recovery reload refused as temporarily unavailable keeps the song and
retries with the network retry timer instead of skipping it. A queue rebuild
that is genuinely offline still skips songs that are not downloaded and keeps
playing the downloaded ones, as in 1.5.1.

Search supplements local results remotely during `checking` and switches to
local-only mode on confirmed `offline`. Device playlists and device radio
stations stay searchable offline; the server station list is empty or failed
then and is skipped without an error. Library startup/hydration retains its
existing confirmed-offline guard. Dispatch listeners that require `online`
(scrobbles, annotations, downloads and required rebuilds) still wait for a
successful probe to trigger recovery work. Scrobble delivery itself retains
its device-connectivity/reconciliation gate and durable retry queue.

On Android the background sync worker also delivers due scrobble submissions
after a successful sync (see "Android background sync post-sync work" in
`docs/features/android-background-sync-recovery-plan.md`). Delivery claims each
row with `ScrobbleDao.tryClaim` (`next_attempt_at` compare-and-set, 2 minutes,
taken with a fresh clock per row) so the worker engine and the app engine never
claim a row at the same time; a `false` dispatch releases the claim. Delivery
is at-least-once: a row can still be sent twice if the process dies after the
server accepted it and before `markDelivered`, or if `markDelivered` hits a busy
timeout (scrobble requests are not retried). iOS has no equivalent yet (#927).
Server plays whose owner is not connected are left out before a batch of 50 for
each server is taken (see the annotation dispatcher below for the ownership rule).

#### Retired Listen Together Feature

Listen Together / Voyage is retired for now. There are no active Listen
Together UI entry points and no active Voyage HTTP, websocket, session,
playback sync, or queue coordination paths.

#### Genres

Genre browsing returned in 1.5.2 (product decision 2026-11-03), after the
2026-09-30 removal (schema 89). Each song's genres come from the OpenSubsonic
`genres: [{name}]` list, falling back to the legacy `genre` string as one tag;
`Song.genres` holds the resolved list. Names are never split on punctuation.
`genreKey` (`lib/src/utils/genre_key.dart`) is the single merge key (lowercase,
spaces, hyphens and underscores removed, empty keys and the dot-only names
"." and ".." dropped, as the genre route cannot carry them) shared by the
song model, the index writer and every query, so "Hip Hop", "hip-hop" and
"Hip_Hop" are one genre while "R&B" and "RnB" stay apart. Albums carry no
genre; an album belongs to every genre any of its songs has.

Storage (schema 108): `songs.genres` and `library_sync_candidate_songs.genres`
hold the JSON list of raw server names (deduped by key), null until a row is
synced after the upgrade (the diff analyzer treats null as changed, so the
post-upgrade full sync fills every song, untagged ones with `[]`). The derived `song_genre_index` (`song_id`,
`genre_key`, `name`, `source`) is maintained lazily like `song_search_text`
and `album_artist_index`: a row is current only while `source` equals the
song's `genres` text plus `genreKeyVersion`, `LibraryDao.refreshSongGenreIndex`
repairs missing or stale rows (it also runs at the end of every sync and
before each genre query), only catalog songs (not provisional, not external)
are indexed, and `clearLibraryData()` empties it. Promotion copies `genres`;
`LibraryCatalogDiffAnalyzer.songNeedsApply` compares the sorted lists, so a
reordering is not a change but a retag is. Display names are the most common
spelling in the library. The genre queries (`getGenres`, `searchGenres`,
`getGenre`, `getAlbumsByGenre`, `getSongsByGenre`) read the local database
only and take a `downloadedOnly` filter.

Existing libraries gain new song fields through `currentLibrarySyncModelVersion`
(now '60': '59' brought genres, '60' artist lists): the startup check runs one
non-destructive forced full sync, deferred on mobile data, and stamps the
version after promotion. An interrupted snapshot is resumed only under the same
sync model, and a resumed full repair asks again for albums filled from the
local library. Permanent downloads
and the rolling cache are untouched. There is no Android Auto genre node;
instead a spoken query that is exactly a genre ("jazz", "jazz music", by
`genreKey`) plays that genre shuffled through the normal queue load
(`_loadGenreFromSearch`), after an exact song or playlist title match and before
the general search. Any other query is searched as before.

UI. `LibrarySection.genres` is a Library page, placed right after Artists:
`sanitizeLibraryPageOrder` inserts it after Artists in any saved order that
predates it, and visibility is `app_settings.show_genres_page` (default on,
added to the schema 108 step) like the other pages. The list
(`library_genres_tab.dart`, a part of `library_screen.dart`) has a search field
(the merge key, so "hip hop" finds "Hip-Hop"), a sort (most songs, most albums,
name with the A-Z rail and non-Latin names under "#") and a Downloaded
filter, all from the page toolbar (funnel on touch, field, sort and pill on
desktop). Its empty state says "Reading Genres" until the library
has finished the sync that reads genre tags (`getLastFullSyncAppBuild()` is not
`currentLibrarySyncModelVersion`), and otherwise explains that genres come from
the server's tags. The genre page (`GenreDetailScreen`, route
`/library/genres/:key` where `key` is the merge key) has Play and Shuffle for
every song of the genre, an Albums grid and a Songs list; both read one page at
a time (`limit` grows as the list nears its end, and restarts at the first
page when the search, sort or downloaded-only filter changes) with their own
search (applied after a 250 ms pause), sort and the downloaded-only filter.
Tapping a song while more of the genre is unloaded queues the whole genre in the
current order, like Play; the page is framed with `DesktopFrame` on desktop and
keeps its tab, search and scroll across a sync republish. `genre_providers.dart` re-reads on the sync
controller's catalog and completion timestamps, because every star or play
count write touches `songs`. Albums and songs show their genres as `GenreChips`
(an album's come from its songs, remote songs excluded; songs show them at the
top of the mobile song sheet and the desktop song menu, never for a remote song).
A chip opens the genre page, or, while the page is hidden, a notice
"Genre page disabled" whose Show action (still working after the sheet closed) opens Settings -> Home & Library with
`focus=libraryPages`: that group opens, scrolls into view and briefly
highlights the Genres row, which carries the 1.5.2 "New" tag
(`SetupHighlight.genresPage`, a standalone highlight: the Library pages group
header shows the tag too while it is new). Global search lists matching genres after Artists
from the local index, so they also work offline, and never when the page is
hidden or a type filter is active; song results do not match on genre text.

Downloaded page (1.5.4). `LibrarySection.downloaded` is the last Library page
and is on by default. It has no settings column (the 1.5 line cannot change the
schema): `sanitizeLibraryPageOrder` appends it to any saved order, and its off
switch is the entry `!downloaded` (`hiddenDownloadedPageMarker`) kept in the
stored `library_page_order` JSON, read by `showDownloadedPageProvider`. Every
writer of the order goes through `encodeLibraryPageOrder`, so a reorder keeps
the switch. `DownloadedTabContent` (`downloaded_tab.dart`) lists
`permanentCachedTracksProvider` joined with `downloadRelatedSongsProvider`
and the song menu (Delete Download lives there); a download whose song is
retained after leaving the server (`serverDeletedAt`) shows and plays like any
other. 2.0 chrome: the page builds its own toolbar, like `RadioTabContent`:
`LibraryToolbar` on touch (rows on the fixed 16 inset) and `LibraryDesktopPage`
(list capped at 1200 px) on desktop, with the search field, Play and Shuffle
(`EntityActionBar`, icon circles on touch) as its actions. The always-on filter
field is gone. The count line "214 songs · 6.2 GB" is the storage toggle
(`onCountTap` / `countExpanded` of the toolbar, `LibraryCountLine`); the
breakdown (format bar and legend from the page's own tracks, "X GB Free" from
`downloadFreeBytesProvider` via `DownloadService.freeBytes`, link to Download
Settings, opened with `?tab=settings`) is closed on every visit. An empty page
hides the toolbar. Rows are `_DownloadedSongRow`: touch is the 64 px
`AlbumListRow` layout (40 px cover, "Artist · FORMAT · size", `LibraryMoreButton`)
with the playback marker; desktop is a `LibraryTableRow` table (Title, Artist,
Album, Format, Size, Time; the more button on hover). Above the songs,
"Downloading" reuses `DownloadQueueItemTile` (at most two rows plus "+ N More
Waiting"; more than three running transfers collapse to one line, see
`summarizeDownloading`); See All and that line open the Queue tab of Downloads.
A "Songs" header separates the two lists only while both show. With nothing
downloaded but a queue running, the Downloading section sits above the standard
empty state with a Browse Albums action.

### Import Guidelines

1. **Feature code should import from feature providers first**:
   ```dart
   import 'package:navis/src/features/player/presentation/queue_provider.dart';
   ```

2. **Use global providers only for infrastructure**:
   ```dart
   import 'package:navis/src/providers/app_providers.dart';
   ```

3. **Avoid circular dependencies**:
   - Feature providers can import from `app_providers.dart`
   - `app_providers.dart` may import feature modules for dependency injection
   - Use exports in feature `*_providers.dart` files for convenience

### Provider Lifecycle

- **Auto-dispose**: Most providers auto-dispose when no longer watched
- **Keep-alive**: the database remains app-scoped; the Subsonic client is
  session-scoped and is force-closed during logout
- **Explicit disposal**: Audio handler and cache managers have explicit cleanup

**Retry policy.** Both the root container (`main.dart`) and the Android
background worker's container use `navisProviderRetry`
(`lib/src/providers/provider_retry.dart`) instead of Riverpod 3's default,
which retries any failed provider ten times over about 40 seconds and reports
each attempt as loading. Only failures that can pass on their own (a dropped
connection, `SubsonicConnectionException`, a socket or timeout error, or
HTTP 429/502/503/504/530) are retried, three times within about 1.4 seconds;
an error the server returned, such as an unsupported endpoint, reaches the
error state at once. Nested `ProviderScope`s inherit the policy; tests that
build their own containers keep Riverpod's default unless they pass it.

**Server-fed lists.** Home's server album rows and the server radio stations
load once per API client, so they run through `reloadWhenServerReturns` (same
file): a load that failed transiently runs again once on each change of
`serverReachabilityControllerProvider` to online, also when it only fails
after that change. Loaded lists and errors the server returned stay. A
transient failure while the status is still online asks the controller for one
check (`joinCheck`, which joins a running one), because with a single address
nothing else pings then.

### Authentication, initial catalog, and teardown

Credential redaction treats URL user info as a credential: request logging and
free-text error redaction strip it, and OS media URL guards reject it. The server password and URL user info use separate keys in the existing secure
credential store, with a memory-only fallback on desktop when platform storage is unavailable (Android and iOS fail the login instead).
Both are plain strings, kept per server profile and named by its `id_key`. The
bare profile (`id_key = ''`) keeps `navis.auth.active_server.password` and
`navis.auth.active_server.user_info`; a keyed profile uses
`navis.auth.profile.<id_key>.password` and
`navis.auth.profile.<id_key>.user_info`. The bare entries are frozen, names and
raw values, because 1.5.x reads and writes exactly them: there is no second copy
and no adoption write. A profile never reads another profile's entry. The
desktop fallback is kept by entry name and is read before the stored value,
which is older than the refused save. Clone diagnostics keeps a keyed
profile's password in memory only.
On macOS every `FlutterSecureStorage` uses the login keychain (`macOsLoginKeychain`: `usesDataProtectionKeychain: false` and the service name `com.navis.app.navis`): the plugin's default data-protection keychain needs a `keychain-access-groups` entitlement no build has, so writes fail with -34018, and its default service name is shared with every other Flutter app using the plugin. Login-keychain items are readable while the login keychain is unlocked; the plugin's accessibility attribute does not apply there. Another process of the same user needs a user prompt to read the secret but can overwrite it without one. After an ad-hoc dev rebuild (the signature changes, and legacy items are bound to it), each of up to four items (password, user info, ListenBrainz token, shortcuts) can prompt separately, a read that waits on a prompt surfaces as the temporary credential-read failure, and sign-out from a rebuilt dev binary can fail with -25244 and leave the item in place. Choosing "Always Allow" or deleting the items in Keychain Access recovers. Developer ID builds signed by `tool/macos_notarize.sh` keep a stable identity, so release users do not hit this. On macOS, desktop shortcut storage goes through the same serialized native queue and 5-second deadline as the credential stores; other platforms call the plugin directly. On iOS every `FlutterSecureStorage` (password, user info, ListenBrainz token, and the shortcut bindings the shell still hydrates) passes `iosKeychain` (`IOSOptions`: accessibility `first_unlock_this_device`, so the items stay on this device, as on Android where backup and device transfer are excluded, service name `com.navis.app.navis`) as `iOptions`: the plugin's default `unlocked` accessibility would make background playback on a locked phone fail to read the session or scrobble keys. A failed iOS keychain write fails the login as on Android (`mustPersistDurableCredentialsOn`) instead of degrading to a session-only login. There is no migration code because Navis has never shipped on iOS; dev installs with older `first_unlock` items still read them (the plugin falls back across accessibility levels) and rewrite them as this-device on the next write. `test/src/architecture/secure_storage_macos_keychain_test.dart` pins both options.
Drift stores the credential-free URL; active configs merge user info back in memory
for HTTP and media Basic authentication, including Android background sync. Loads
scrub legacy URLs once; signed-out profiles are scrubbed without restoring secrets.
Both sign-out modes delete the bare profile's two entries (no keyed profile can
be signed in yet), and both clear the ListenBrainz secure
token, username, token-valid flag and scrobbling enablement through the existing
store and targeted settings writer.
The auth store logs credential deletion failures and never throws, so sign-out
always completes; the ListenBrainz token clear throws into teardown warning
reporting only when the overwrite also fails. When a delete fails (for example
-25244 on a rebuilt macOS binary) both stores overwrite the key with an empty
value, which reads as absent. If the overwrite fails too, the key is remembered
as cleared in memory until a later save succeeds, so the previous account's user
info, password or token is never read back in the same session. After a restart
the empty overwrite still covers it when it succeeded; when both failed the old
value can return, a known gap that mainly affects ad-hoc rebuilt dev binaries.
Profile identity excludes URL credentials.

A sign-out step that runs past its time limit is abandoned and starts no further
write: database steps ask, as the first statement of their one transaction and so
under the writer lock, and throw. A wipe that had already committed still deletes
its files, except those a `cached_tracks` row names again.

Credential read failures are transient and must never sign the user out or
delete secure data. Auth and external scrobble storage disable Android's
`resetOnError` while retaining the default namespace and ciphers. The auth
store throws `CredentialReadException` when a platform read fails without a
session fallback; only a successful read returning a missing or empty password
marks the retained profile signed out. A password-only session fallback also
allows absent optional URL credentials of the same profile when platform storage is unavailable.
After hydration, credential stream errors retain the active session and API
client; a later row emission or refresh re-reads storage. Provider bootstrap
retries this exception with `navisProviderRetry`; after those retries are
exhausted, each audio bootstrap retry invalidates the failed credential provider
before hydration, bounded by the existing bootstrap cadence. Clone diagnostics
also retry a failed backing credential load on the next read. The headless
Android worker reports `transientFailure` with `retry: true`. Sync reads fail
the attempt without changing authentication. Unreadable credentials stay in the
loading session phase, so the startup session hold keeps covering `/login` and
its recovery panel (restart, copy details, sign out) is the way out; the app
never shows the sign-in form for a credential failure.
The hold lies above the router's Navigator, so the wipe asks inside the hold
instead of in a dialog. It takes the keyboard when its buttons appear and hands it back
to the app when it lifts. After the question, Cancel or a finished action its
buttons take no pointer press for 800 ms, extended by each press, so quick taps
never answer it, and the keyboard starts on Cancel. It stays while an action
runs and, after a failure, until another action answers it; no sign-out starts
once it is leaving. A signed-out session ends it at once.

Connection probes always start with token authentication, regardless of the
reported API version. Only Subsonic code 41 (token authentication unsupported)
permits a legacy retry. That retry is blocked for non-loopback HTTP servers and
asks the user to connect over HTTPS; code 40 never sends a reversible password.

**Cleartext `http` server addresses.** Android's `network_security_config.xml`
permits cleartext only for `127.0.0.1`/`localhost`, and iOS sets
`NSAllowsArbitraryLoads` to false; Navis changes neither (#847, decision A). That is enough because only native code is
governed. API calls, downloads and cover art go through Dart's `HttpClient`,
which neither policy covers. Audio reaches ExoPlayer/AVPlayer only through
just_audio's Dart loopback proxy: every player is built with
`useProxyForRequestHeaders` on non-desktop platforms (`playerRequestPolicy` in
`navis_audio_handler.dart`), so `lockCachedStream`, `directStream`,
transcode-offset seeks and radio all present a `127.0.0.1` URL to the native
player. Desktop hands URLs to libmpv directly, with no policy. Making the proxy
flag `false` on mobile would break every `http` server and station on those
platforms; a test pins it.

`buildSubsonicAuthQuery` (`lib/src/api/subsonic_auth_interceptor.dart`) is the
single builder of the `u`/`v`/`c`/`f` and token (`s`, `t`) or legacy (`p`)
parameters. `SubsonicAuthInterceptor` uses it for API requests and
`SubsonicApiClient` uses it for stream, download and cover-art URLs; add new
auth parameters there, not at call sites.

Navis retains one local server/account profile. Its stable identity is the
normalized server base URL plus trimmed username. Schema v61 stores
`server_config.is_authenticated` separately from the non-secret profile:
keep-data logout clears secure credentials and marks the row signed out without
discarding its committed catalog, sync generation, provider tuning, timestamps,
or Navis capability metadata. Reauthenticating the same identity updates that
row in place. A different identity must traverse the explicit destructive
replacement boundary before its credentials can be stored.

Schema v143 gives that row an identity: `source_type` (`subsonic`), `id_key`,
`fingerprint`, `source_data`, `removed_at` and `sort_order`. Nothing reads
`source_type`, `fingerprint`, `source_data` or `sort_order` yet. `id_key` never
changes: it is empty for the one profile, and any further row an older step
finds gets a random suffix and is marked removed (`removed_at`), never deleted;
reads skip removed rows. `fingerprint` is the SHA-256 of the lower-cased
`<credential-free url>|<username>` of the address the row was created for,
or had when it was upgraded to v143 (`accountFingerprintFor`); editing the address or signing in again does not
change it. Both columns are unique. A second row of the same account gets a
hash of its own, or none, so the index can never stop the database from
opening. It is not the importer's manifest hash and not the capabilities JSON's
`serverFingerprint`.

An id of a keyed profile is `raw~id_key` everywhere in the app; raw ids exist
only between `SubsonicApiClient` and its server. The client adds its key to
every `id`, `parent`, `albumId`, `artistId` and `coverArt` in an answer
(library ids under `musicFolders` excepted) and removes it from every id
parameter it sends. A client is never given another profile's id: any such
parameter throws `ForeignIdError` (a bug, not a server failure) and nothing is
sent. Callers find the owner with `sourceForProvider`; queue and Android Auto
artwork of another profile is left out. A keyed cover address carries the raw id in its query and
the full one in its fragment (`coverArtIdOf`). With `id_key = ''` nothing is
changed.
The fragment stays in the app: cast and system media surfaces get the address
without it. `ext-deezer-*` ids the app builds itself take the connected
server's key too.
A sync writes only when the client's key is the `id_key` of the synced
profile's row (`_serverToWriteFor`), and no other client is asked or heard
(`_askAs`). Otherwise, or when the server is replaced or signed out, the run
ends as a silent failure (`staleClient`) that counts for no backoff and is tried
again after about a minute. A cancelled run stays cancelled.

Schema v144 gives `songs`, `albums`, `artists` and `playlists` their owner,
`server_id`. The DAOs set it on insert from the row's id (`parseSourceId`,
through `SnapshotWriteGuard`), so callers pass none; an update never clears it.
The migration gives existing rows to the unkeyed server. It is null only for
device playlists, or while no server row exists: a library whose server row the
keep-data sign-out or a lost password in 1.0.0 to 1.1.1 deleted, or one that a
half-failed wipe in 1.2 to 1.5.5 left without its server row. Rows 1.5.x writes
after a downgrade have no owner either; the next upgrade repeats the step and
fills them. The sign-in that inserts a server row claims all ownerless rows in the
same transaction, clears their likes and ratings (the first sync brings the
account's own) and deletes what waited to be sent to, or was read for, an
earlier account: likes, ratings, scrobbles, ListenBrainz feedback, sync work
and candidates, queued downloads and moved parent evidence. Downloads stay.
The same user signing in again loses unsent work there too: it cannot be told
apart from another account. Signing in again to a kept row claims and deletes
nothing.
A sync of one server leaves every other server's rows alone. A method that
takes entity ids needs no filter, as an id names its server: the filter
belongs where the ids are collected. A method that reads a whole set for the
sync (stale rows, likes, waiting and due albums, ranks, identity candidates,
server playlists) takes `required int? serverId` and matches it exactly, so
null means the ownerless rows, never all rows, and a row without an owner is
never touched while a server row exists. For good, two things stay global: the
clean-up of provisional rows nothing holds, and the derived indexes. The
identity matcher never pairs rows of two servers, and a remap across them
throws. Display, search, genre and count queries, download matching and the
wipe still read every server until the one-profile limit is lifted;
`test/src/architecture/library_scope_test.dart` lists each unscoped query, and
each sync call of a display or step 6 query for every server, with its reason,
and fails on a new one. It reads source text, so review still covers the cases its header names.

The foreign key is `ON DELETE RESTRICT`: the
full wipe empties the four tables, and again in the transaction that deletes
the server row, for rows written in between. If the reset fails, the row stays
with its library, signed out, so another account is still refused until a
Replace succeeds.

Schema v120 adds an optional second address of the same server
(`server_config.alternate_url`, credential-free, plus `alternate_is_internal`:
true when it is the home address and `url` the outside one). `url` stays the
identity everywhere (profile key, sync fingerprints, replacement guard); the
second address is transport only and never changes identity. A new two-address
sign-in stores the outside address as `url`, because LAN addresses change. The
replacement guard accepts either address as the same profile (same username):
a re-sign-in through the second address keeps the retained `url`, and a
candidate with two addresses replaces only the non-identity one. The second
address cannot carry user-info and must differ from the first
(`ServerConfigRepository.updateAlternateAddress`, `_matchRetained`).
`SubsonicApiClient.identityUrl` keeps `connectionIdentity` stable when the base
URL switches between the two addresses.

`ServerAddressRole` (`internal`/`external`), `addressOrder` (home
first; outside first on cellular without a VPN; a remote `http` address is
skipped under legacy auth) and `urlFor` (`features/auth/domain/server_address.dart`)
are pure. `activeServerAddressProvider` holds the active role as runtime state,
seeded to the primary address (`primaryRole`, the one signed in with) when the
session, username or either address changes (`serverSessionKeyProvider`; never
on network flips, a password or API-version edit), so credentials never reach
an unprobed LAN address; only `use` moves it (the reachability controller,
below); `subsonicApiProvider` watches it and the
reduced `serverTransportConfigProvider`, builds the client on `urlFor`, and
returns no client when legacy auth would go to a remote `http` address. It must
not watch the reachability controller (`pingServerProvider` watches it).
`SubsonicApiClient.authenticateCoverArtUri` rebases a cover URL minted on either
address (`serverUrls`) onto the active one, and the system media-session art
fetch runs through it. `onTransportFailure` fires only for connection errors,
connect timeouts and TLS handshake failures. `probeServerAddress`
(`features/auth/data/server_address_probe.dart`) is a one-shot probe with no
retry: an unauthenticated `ping.view` must return a `subsonic-response`
envelope (of the expected server `type`, when known) before credentials are
sent; HTML, a foreign envelope, an auth error or any transport error mean "not
this address". The headless Android worker resolves its base URL with
`resolveReachableServerUrl` (internal 2 s/3 s, outside 5 s/8 s windows; no
mid-run failover). Only keep-data
logout, wipe logout and `clear()` delete the stored password (a sign-in
that fails after its password was stored deletes the entries of that profile). Reading the
active server while no row is authenticated returns nothing and leaves the
password alone, because sign-in stores the password before it marks the row
authenticated. An earlier read path deleted it in that gap, so a sign-in after
a keep-data logout lost its password and the next credential read (for
example an artist page's targeted sync) signed the user out again.

Schema v121 stores legacy authentication per profile
(`server_config.use_legacy_auth`, default false): the sign-in probe finds out
that a server rejects token auth, and `ServerConfigRepository.save` persists
the result. Before v121 the flag lived only in the saved model, so the active
server stream (re-emitted after every sync write) dropped it and a legacy-only
server broke mid-session and after a restart. Every reader (`subsonicApiProvider`,
the Android worker, reachability and sync fingerprints) now gets it from the
row. A keep-data sign-out keeps the flag, and re-sign-in always overwrites it
with a fresh probe; `_matchRetained` ignores it, since a server that changes
auth mode is still the same profile. Legacy auth is refused over remote plain
http: `save` throws `SubsonicInsecureLegacyAuthException`, and a stored flag
never maps onto such a URL (`isInsecureRemoteHttpUrl`). Existing profiles
migrate to token auth; one re-sign-in fixes a legacy-only server.

Routing derives a compact `SessionRoutePhase`. A newly authenticated profile
without a usable catalog stays on the full-screen `/initial-sync` rebuild route.
Promotion alone does not admit Home. A complete run requires no blocking album
hydration, artist verification, or candidate and durable full-sync evidence
(`server_config.last_synced` or `library_sync_state.last_catalog_synced_at`).
Pending albums with valid persisted incomplete server-detail classifications
do not block completion or freshness; they remain queued for retries.
A validated catalog published in that run is also usable when every remaining
canonical album has a valid incomplete-detail classification. The controller
stores `library_sync_state.initial_catalog_usable_at` for both successful and
partial incomplete-detail completion, and keeps the completion warning.
Successful completion remains current; the partial exception admits onboarding
or Home across restarts without claiming full freshness. All full-screen rebuild
reasons share the incomplete-detail completion predicate. Other failed, deferred,
or partial runs keep retry and sign-out actions; offline and metered conditions
retain their retry/consent behavior. While server reachability is `checking`
and device policy permits a connection, rebuilds show preparing progress without
Retry. Existing reachability and policy listeners resume the run automatically
when online, or show the network wait after a confirmed outage or offline policy.
Pending albums continue through eligible incremental
checks.

Every full-screen reason that erases the old library first (cache upgrade,
manual reset, playback recovery) does so only when the device policy allows a
connection, mobile data is agreed to and the server has just answered; until
then nothing is deleted. The `online` status is not enough, because nothing asks
an online server again until a request fails: the rebuild controller sends a
new check right before the erase (skipped while the server is known to be
offline, given up after three times `cacheUpgradeServerWaitProvider`). All
three also write `CacheSystemStateDao.renewalStartedId` right before erasing
(value 1), then, in the erase's own transaction, the epoch the library was erased
for; the next epoch stamp removes it. While the marker is there the renewal is
required, also with the stored version current, so a reset cut off after its
erase comes back as the cache-upgrade rebuild at the next start. That start erases
once per marker: one that finds it at the current epoch only rebuilds, and a
marker still at 1 (killed before the erase committed) erases again. Nothing after
that commit can lead to another erase: the cover-art clear runs before it and the
integration-match clear after it, and either that fails is logged, not retried
by erasing. A manual reset or playback recovery keeps its own route, and while an
upgrade is due it is that upgrade: it erases only if that upgrade has not already
erased. With no upgrade due (the stored version is current), each newly asked
reset erases, also past the marker a cut-off one left. With an unreadable app
version a reset writes no marker.

The cache upgrade's own erase also needs the sync lease and, while the old
library is still whole, a server that reports no running library scan (no scan
status, a refused or an unanswered read count as none). It runs holding the
lease, with the database erase write-fenced, and only if the gate still holds the
route. Without both, nothing is erased and
`CacheUpgradeGate.openOldLibraryForNow` opens the app with the old library. A
library that is already partly or fully erased stays on the rebuild screen when
the lease is refused. A reset the person asked for erases at once, scan or not,
but it too holds the lease, so that a worker which passed its own check before
cannot write into the empty library: refused, nothing is erased, and the screen
waits and tries again.

The erase records the catalog generation it starts from
(`CacheSystemStateDao.erasedGenerationId`, written in its own transaction); a
rebuild that completes clears it. Once this rebuild erased the library (an
upgrade: the marker names the current epoch; a manual reset or playback recovery: this
visit erased) and a higher generation was committed, the rebuild is done when a
run ends `partial` or with a passing failure, or when it cannot start for want
of a server or of mobile-data consent: it stamps and opens the app, and the
ordinary sync fetches what is missing. A sign-in or other lasting error still
offers Retry. Until that commit nothing else may make rows live: the app holds
automatic syncs while a required renewal is pending or a reset screen is open,
and runs a held one once that is over, however the screen ends. The Android
worker does nothing while the generation equals the recorded one. It checks
before it asks the server, and again under the sync lease, before it records a
run attempt or writes anything to the library.

Once the library is erased, a rebuild screen that cannot finish heals itself and
no screen erases a second time. It says that it is waiting and starts again after
1 minute, doubling to 15, after a refused or lost lease, a deferred run, a locked
database (also during the erase, and however often it came before,
`LibrarySyncState.databaseLocked`), a cancel nobody asked for there, and a
transport failure (timeout, lost connection, 429, 5xx) when the server answers
again. A `collecting` snapshot (also of a partial run) retries, after 5 and 10
seconds first when no scan runs. Only a timer run lengthens the wait. The time
of the next start survives waiting for the network: a returning network starts a
run only once it has passed. Going offline, or onto mobile data without consent,
during a wait shows that network wait at once. Retry starts at once. A return to the foreground or
to the desktop window also does, unless the server's `Retry-After` is still
running, and a `Retry-After` longer than the wait delays the timer too. A run
that fails while the server no longer answers waits for the network, also when a
check still running then ends offline; neither wait shows the ended run's
progress. A first setup, a sign-in or other server error, an answer over the size
limit and a damaged database do not heal: they keep Failed and Retry (or the
repair page), and returning to a Failed screen starts nothing. Retry timers end
with the visit (route closed, sign-out, server change); the mobile-data consent
lasts exactly as long.

A large deletion held on a rebuild screen after its erase has no Apply button
there. While the recorded generation is unchanged only the rows the erase kept
are live, so the screen approves exactly the held set with the one-time
confirmation of Apply Library Repair; liked, rated, queued and downloaded items
stay, live or in Unavailable Items. A set that grew, or a running scan, is
approved by the next timed try. Once a catalog was committed since the erase (a
higher generation, or for an upgrade the current epoch stamp) the hold is not
approved: the app opens and Settings > Sync shows it. An ordinary check can also
refill an erased library without raising the generation. When one ends, however
it ends, and the library holds an album with no upgrade due, the sync controller
removes the renewal marker (#1854): no rebuild screen comes up and Settings >
Sync asks about a later hold. Without a recorded
generation it is approved only while the renewal marker is set and no album is
confirmed. A first setup never approves anything.

The erase also takes the other stored servers' libraries, so it drops their
readiness, and each sets up again at its next sign-in. The diagnostics reset
marks the erase due first and therefore always erases.

The router follows `cacheUpgradeGateProvider`, not
`cacheSystemUpgradeRequiredProvider` (which stays true until the rebuild
finished). A required cache upgrade holds the rebuild route unless the old
library is still whole and the renewal cannot start: a running library scan or a
held lease (above), or no server answers (device offline, confirmed
`offline`, or no first answer within `cacheUpgradeServerWaitProvider`, 5 s).
Then the app opens with the old library, so downloads and cached songs play.
Once opened, the rebuild route returns when the server is online, nothing has
played for `cacheUpgradeIdleWaitProvider` (5 minutes), the connection is not
metered, the server then answers `networkReconciliationProvider`, no library
scan runs and the sync lease is free. Without all of that it waits the same time
again; music
restarts the wait and drops a running check. The next launch asks anew. After
the erase the route stays, also across restarts, until a rebuild succeeds.
While a cache upgrade is required or undecided, the app's own startup, sign-in
catch-up and automatic checks stand down and resume after the rebuild. A manual
sync and the Android background worker may still sync the old library, which
the rebuild then replaces.

First setup owns catalog sync until readiness: startup, automatic
checks, and Android workers defer without arming or persisting a new automatic
deadline. Android reports this as `deferredSetup`. Setup waits for any active
catalog run and queued successor before reading the committed generation and
choosing its first-catalog request or full scan. Successful readiness records
also stamp the required sync model and cache epoch before the controller's
catalog future completes. Startup and cache-upgrade checks drain active catalog
work before reading readiness and installation stamps, including when the engine
has already published `last_synced`. Server-state and readiness listeners schedule work in
the controller's async zone rather than inheriting the executor's write fence.
Readiness restarts the automatic schedule at now plus the configured interval
and resumes the startup pass, avoiding a redundant sync-model repair. Without
that gate an automatic run started at launch could publish the catalog first and
turn setup's queued request into discovery that cannot publish, ending setup at "could not be set up". First
setup without a committed catalog requests the planner's first-catalog
snapshot. When a committed generation (or `last_synced`) already exists
without readiness evidence, for example after an interrupted setup and
a keep-data sign-out and sign-in, setup and every retry run the explicit full
scan (`forceFullSync`) that cache upgrade uses: an incremental discovery pass
never publishes a catalog in its own run and stops at per-run budgets, so it
could never satisfy the readiness predicate. A completed profile keeps its
full-sync evidence across keep-data sign-out and returns directly to Home,
where one catch-up Check for updates runs at once.
The rebuild controller behind every full-screen reason is an autoDispose
family scoped to one route visit. Each visit starts from idle and runs its own
rebuild. A run or a cancel-and-sign-out holds a keep-alive link, so its
readiness or cache-version bookkeeping completes after the route closes, and
the controller is disposed afterwards. A visit is also scoped to one
signed-in session. `build()` watches the active server identity. A quick
sign-out and sign-in can bring back the still-mounted route during its exit
transition, and Riverpod keeps the notifier instance across rebuilds. So a
session change starts a new visit, supersedes earlier runs by epoch, and only
starts work while a session exists. A finished, failed or cancelled visit
therefore never reaches a later sign-in, server change or repeated rebuild
request. Retry within one visit keeps its prepared cache reset. Sign-out steps
fail softly. If a cancel-and-sign-out leaves the session in place, the screen
returns to a failed state with Retry instead of staying on "cancelling".
This policy is recorded in
[the full-screen partial-readiness decision](decisions/2026-09-20-fullscreen-sync-partial-readiness.md).
The shell may observe an authenticated session before the credential-backed
sync engine is constructed. Its automatic startup and periodic passes wait for
that engine and retry their startup pass when it arrives; only an explicit
user-triggered retry exposes a persistent unavailable-engine failure.

All logout callers use the injected, single-flight `SessionLifecycleService`.
A concurrent call joins the running sign-out unless it asks for a wipe during a
keep-data run: that wipe is chained to run after it (wipe wins), and a keep
request during a wipe joins the wipe.
A wipe whose server-data reset fails ends like a keep-data sign-out: the server
row stays, signed out, so the left-over data keeps its owner and another account
still has to replace it. That, or a server row that could not be deleted, sets
`signOutWipeFailedProvider` (in memory only; false again at the next sign-out
or successful sign-in). The login screen shows it as inline text, because the
redirect there takes the app shell's notices with it.
Its ordering is API cancellation → awaited sync stop → sign-out fence of every
sync lease → download stop → playback/radio session reset → transient
UI/mix/timer reset → pending mutation/work cleanup → optional server-data/file
reset → authentication invalidation in `finally`. Keep-data sign-out holds the
unsent likes and ratings (`star_sync_queue`) and server plays for the next
sign-in of the same account, which also releases actions put off by a rejected
password; unsent ListenBrainz listens and likes go with the token. A different
account can only enter through the server-data reset, which empties all queues. Every step runs through one
`attempt` helper that bounds it with a timeout (5 s for API cancel, UI reset and
notification; 10 s for Android-worker cancel, playback reset and the ListenBrainz
token; 20 s for downloads; 30 s for the sync cancel, the fence, each database
clear and cover art; 180 s for the server-data wipe, which deletes files; 60 s
for authentication), logs its duration, and on a timeout or error logs a
warning naming the step and goes on. An abandoned step's late result is
ignored and it starts no further database write (see above), so a hung step costs at most its bound, and credentials are always
cleared (`clear()` and `signOutKeepData()` clear the credentials before the
database write, so a stalled database cannot keep the password; the phase
callbacks are guarded and can never skip a step). The sync controller counts
session generations (bumped at sign-out and on an account switch, not on a
cancel): an abandoned run, its progress posts, its automatic-check
rescheduling and a late `cancelAndWait` tail from an earlier generation write
nothing into the next session (the progress throttle included), and sign-out
dismisses the sync progress notification itself, once early and once more
after the credentials are cleared. Timeouts are silent for the user (no notice).
The fence step replaces every server's `library_sync_execution_lease` row with
a sentinel (`owner_kind = 'signout'`, unexpired for 15 minutes, a token no run
holds). The write fence checks the lease on every write and at commit, so a
run that ignored its cancel (or an Android worker on its own connection) fails
its next write with `SyncLeaseLostException` and rolls back, and no run can
acquire the lease while the sentinel stands. The row is not deleted because a
run starting after a delete would insert a fresh lease and write during the
wipe. A busy writer lock is retried with a 50 ms to 1 s back-off until the step's
bound, and no try starts once the step has given up. The sign-out wipe (`ServerDataResetService.reset(fenceSync: true)`) writes
the same sentinel as the first statement of its transaction, so a failed fence
step still leaves the wipe fenced; diagnostics resets keep the default and do not
block sync. A wipe removes the
sentinel with its server row (cascade); keep-data sign-out keeps the row, so
`ServerConfigRepository.save` clears the sentinel at the next sign-in, and the
15-minute expiry heals a sign-out that was killed midway. The sync run's
bookkeeping writes after its fenced section touch only `server_id` tables that
cascade on the server delete; no write to an unscoped content table happens
outside a fence.
`sessionTransitionProvider` publishes one coarse phase per group of steps
(`stoppingSync`, `clearingData`, `finishing`, then `idle`); the cancel-and-sign-out
screen and the server settings sign-out button show it ("Stopping sync…",
"Clearing data…", "Signing out…"), and the diagnostics `transition` field
reports it.
`NavisPlaybackHandler.resetSession()` supersedes transport and queue work,
stops radio metadata, crossfade and cache sidecars, empties both decks and the
media session, persists an empty queue, and emits idle state. Download teardown
tracks progress writes and background cover-art/lyrics/notification tasks so
late completions cannot recreate queue state after `stopAndWait()`.

### Testing

- Feature providers should be tested in their feature test directory
- Mock dependencies using `ProviderContainer` overrides
- Test provider state transitions and error handling

## Agent Runtime Control Plane

The agent runtime API is a non-production control and observation plane for a
real Navis process. It complements automated tests; it does not replace the UI
or introduce a second implementation of feature behavior.

The current implementation starts `SyncDiagnosticsServer` on Linux, Windows,
macOS and Android profile builds:

1. `main.dart` accepts diagnostics only in a supported profile build with a
   valid mode and a desktop handshake path when applicable. Android supports
   read-only `primary-certification` observation with a handshake in the app-specific
   external files directory; host tooling reaches loopback through `adb
   forward`. Android clone diagnostics require a sidecar package and an
   isolated database/cache root in that package's scoped storage.
2. Clone mode opens an isolated database and cache tree. Primary certification
   uses the normal profile only with the launcher's backup and mutation
   restrictions.
3. After `runApp`, the server binds to IPv4 loopback on an ephemeral port,
   creates a random bearer token, and writes its port, token, process ID, and
   mode to a handshake file. Linux/macOS profiles apply mode `0600`; Windows
   relies on its per-user diagnostics directory and does not invoke a POSIX
   permission command before starting the request loop. On Android, the host
   receives the handshake from the app-owned native bridge in
   `getExternalFilesDir(null)/navis-diagnostics`. Android startup resolves
   `isSidecar` by comparing `PackageInfo.packageName` with `com.navis.app.navis`
   and creates `artifactRoot` below `getExternalStorageDirectory()`, which maps
   to the same app-specific external files directory. These lookups use the
   application context and do not wait for MainActivity to attach to
   audio_service's warmed engine. Clone bootstrap checks identity and creates
   the directory before Drift opens. The `com.navis.app/diagnostics_handshake`
   activity channel retains `publish`/`clear` and the sidecar fixture-tree
   lookup; the bridge validates and replaces the bounded handshake before
   the loopback server begins serving.
   The headless background-sync callback is also retained as a
   `@pragma('vm:entry-point')` root-library forwarder in `main.dart`: Android's
   named `DartEntrypoint` resolves from that root library in profile/release
   builds, then delegates to the UI-free library-sync entrypoint.
4. Authenticated feature actions run through the root `ProviderContainer` and
   the same controllers, repositories, DAOs, and audio handler as production
   interactions. Broad sync actions specifically join the production
   `LibrarySyncController`, so diagnostics cannot create a competing repair
   alongside startup or UI work. Status and report endpoints expose bounded, non-secret
   observations for assertions.
5. `POST /v1/shutdown` closes the server, removes the handshake, disposes the
   provider container and diagnostics database, and exits the process.

Clone diagnostics wrap the root Flutter application in a diagnostics-owned
`RepaintBoundary`. Android primary certification uses that same boundary only
for authenticated, read-only screenshot capture; its artifacts stay below the
package's scoped external diagnostics directory, while all route and feature
controls remain disabled. `GET /v1/presentation/status` reports the live route and
viewport plus post-bootstrap app readiness,
`POST /v1/presentation/navigate` drives the real `GoRouter`, and
`POST /v1/presentation/screenshot` waits for a completed, animation-settled
frame before writing a 1.0-ratio PNG below the validated artifact root
(`"pixelRatio":"device"` captures at the device's resolution instead, for
marketing screenshots). The server creates filenames,
returns only relative path/dimension/digest metadata, and protects the
screenshots directory and files with modes `0700` and `0600`. Non-route UI uses
narrow production-controller actions such as the queue/Now Playing
`POST /v1/presentation/player-overlay`; the control plane has no generic
coordinate-click interface. Clone-only `POST /v1/presentation/press
{"key":"<ValueKey>"}` calls the production callback of the onstage button with
that widget key (or the first enabled button inside it) and reports `pressed`;
it never synthesises pointer input.
After a presentation search, clone-only
`POST /v1/presentation/search/play` can select one of that sanitized result
set through `QueueController.replaceWithSongs`; it exists only to validate the
same remote-result playback and Now Playing path used by the Search UI.

Desktop volume diagnostics use `GET /v1/playback/volume`,
`POST /v1/playback/volume`, and
`POST /v1/playback/volume/toggle-mute`. Mutations are clone-only and invoke
`PlaybackVolumeController`, which in turn applies the real audio handler and
persists through `SettingsRepository`; the control plane never writes the
settings table directly. `tool/volume_memory_diagnostics.sh` repeats this flow
across clean process restarts.

Song-row presentation diagnostics use the read-only
`GET /v1/presentation/song-indicator?songId=<id>` endpoint. It reads the same
production presentation provider as the UI and returns only indicator state,
selection, marker, app-owned semantic roles, and color roles. These values are
not a live accessibility-tree traversal. It does not return song metadata.
`tool/playback_indicator_diagnostics.sh clone` verifies current, inactive,
paused, switched-song, app-owned screenshots, and clean-restart behavior
against an isolated Linux profile.

Weekly-playlist presentation diagnostics can enable the clone-only
`cachedListenBrainzPresentation` override. The production discovery provider
then reads the most recent isolated `listenbrainz_weekly_cache` entry without
copying a secure token, making mixed local/remote rows available to app-owned
screenshots. The override never runs in primary-certification mode and neither
the API response nor runtime evidence exposes the cached username.

Sync diagnostics expose terminal `durableRuns` history through
`GET /v1/sync/ledger`, with request/attempt IDs, typed origin/intent/target/plan,
safe outcomes and aggregate counts. `GET /v1/sync/attempts` supplies redacted
endpoint telemetry. This history is a diagnostics record; `library_sync_work`
remains the durable scheduling queue. Action diagnostics wait for the controller
request to settle before correlating newly completed history rows, including
companion auxiliary work.

Authentication lifecycle diagnostics use bounded `GET /v1/session/status`
plus clone-only initial-sync retry/mobile/cancel, sign-out, and
`reset-initial-state` actions. The reset endpoint invokes production
cancellation/playback/reset services and `ServerDataResetService`; it does not
edit the database directly. `tool/auth_lifecycle_diagnostics.sh clone`
points each isolated clone at a deterministic loopback Subsonic fixture, seeds
its credential from a mode-600 diagnostics file, and exercises offline
recovery, safe promotion, screenshots, restart, real playback-to-sign-out
teardown, and setup cancellation. Clone-mode credential writes and clears stay
in memory, so these destructive actions can never clear or replace device
secure storage. `GET /v1/session/status` reports the route-owned initial-login
rebuild controller when mounted, falling back to the session phase and catalog
sync status when no controller exists. Observation never instantiates a rebuild.
The initial-sync retry/mobile/cancel routes act on that same mounted controller
and return conflict when it is inactive. Cancel uses `cancelAndSignOut`, keeping
local data just as the screen does; there is no second setup state machine.
Clone-only `GET`/`POST /v1/presentation/library-rebuild` reports the route-owned
full-screen rebuild controller for a given `reason`, and can `retry` or press
its `cancelAndSignOut`. It reports `inactive` rather than instantiating an
unmounted controller, because instantiation starts a rebuild. The
`existing-catalog` mode uses these to verify keep-data sign-out, cancellation
and wipe sign-out followed by a new sign-in in the same process. The mounted
rebuild controller watches session identity, so a new session starts a new visit
and supersedes the old run.

Clone-only `POST /v1/session/connect` validates and saves a server session
through the production connection service without starting a rebuild merely to
build its response. The required rebuild screen owns the interactive first-sync
request; the library controller coalesces
any overlapping automatic pass. Observing a newly connected session must not
upgrade it into an interactive Repair Library request.

`GET /v1/session/server-address` reports `hasAlternate`, `activeRole`
(`internal`, `external`, or `primary` without a second address),
`switchCount` and `lastSwitchAt` from `ServerReachabilityController`, never an
address or host. Clone-only `POST /v1/session/server-address/recheck` runs a
home check now; an integer `dwellOverrideSeconds` replaces the dwell for that
check only. `POST /v1/session/connect` also takes `alternateUrl` and
`alternateIsInternal`.

Cache diagnostics expose sanitized `GET /v1/cache/status`, including whether a
mandatory cache renewal remains pending but never a cache-system version or a
file path. Clone-only
`POST /v1/diagnostics/cache/corrupt` removes the backing file for a named
isolated cache entry, while `POST /v1/cache/maintenance` runs the production
cache-pruning path. Startup performs the same bulk sweep, and playback source
resolution removes an individual missing cache record before streaming fallback
so a live filesystem deletion cannot leave stale cached/downloaded UI state.
Neither endpoint returns local file paths.

New control-plane capabilities should remain feature-scoped, expose separate
action and status/query contracts, return structured errors, and support
deterministic completion or bounded polling. They must have server contract
tests. Direct provider or database mutation is reserved for clearly named
isolated fixture setup and fault injection; normal actions must traverse the
production path.

The security boundary is invariant across future platform adapters: the API is
unavailable in release builds, loopback-only, bearer-authenticated, short-lived,
and must not expose credentials, tokens, private server URLs, stream URLs, or
raw cloned records. Native service APIs remain authoritative for platform
integration only, including MPRIS on Linux, SMTC on Windows, and Android
media-session/MediaBrowser behavior; they do not replace the Navis API for
Flutter state. AT-SPI and other external desktop/accessibility automation are
outside this control plane and prohibited unless the platform accessibility
bridge is explicitly under test with user authorization. See
`docs/development/development-workflow.md` for the mandatory validation loop and
target-selection rules.

## UI Component Organization

### Theme and design tokens (`lib/src/theme/`)

- Schema 97 adds `app_settings.now_playing_background`: `tinted` (default),
  `artwork` or `plain`. The guarded 92→97 migration maps the retained legacy
  `art_tinted_now_playing` boolean to `tinted`/`plain`. The enum model field and
  `nowPlayingBackgroundProvider` are authoritative. The retained boolean is
  only a historical migration source: active writes, full saves and resets do
  not update it, and there is no legacy model field, provider or DAO writer.
  Appearance uses the production DAO's targeted writers consistently;
  SettingsRepository maps and saves the typed model and onboarding changes.
- App-wide Density covers Home and lists using the existing `home_density`
  column, with `comfortable` (default) or `compact`. `densityProvider` exposes
  `NavisDensity`; the model's `homeDensity` is typed too. Home reads the same
  provider directly, with no string provider or legacy DAO writer.
  Unknown stored values and unloaded settings use the defaults. The background
  choice joins the setup highlights registry for 1.5.0; Density
  is a renamed existing setting (it also tightens playlists and artist lists)
  and has no New tag. Both appear in diagnostics.
- Now Playing parts (`now_playing_seek_bar.dart`, `now_playing_transport_controls.dart`,
  `now_playing_actions.dart`, `now_playing_info_chip.dart`): the seek bar,
  transport, action row and info chip are public, provider-free widgets. They
  take a `NowPlayingViewModel` (`now_playing_view_model.dart`, no position and
  no buffer), live progress as a `ValueListenable<NowPlayingProgress>` and
  actions as callbacks. A library-private connector per part
  (`now_playing_live_parts.dart`, `_NowPlayingInfoPanel` in the metadata
  panel) reads the providers, builds the callbacks and keeps the old class
  name that the layout builders and geometry tests find. A ticking position
  therefore rebuilds only the seek bar. Leaf consumers (EQ and Speed quick
  buttons, cast button and volume slider, queue shuffle badge, Mix button)
  stay embedded and read their own state. The cover (`now_playing_cover.dart`:
  `NowPlayingCover`, `nowPlayingArtUrl`, the shared art URL the backdrop and
  the radio cover both read) and the title block
  (`now_playing_title_block.dart`: `NowPlayingTitleBlock`,
  `NowPlayingArtistLink`) follow the same shape. The Up Next row's data
  branch is the public `QueueTrackTile` in `queue_track_row.dart`; the row
  keeps the swipe, remove semantics and the loading, error and unknown-track
  rows.
- Now Playing Background (`now_playing_backdrop.dart`, `now_playing_artwork_background.dart`):
  `NowPlayingBackdrop` owns image resolution, tint prewarming, failure fallback
  and surface decoration for `NowPlayingScreen`, including the desktop stage.
  Tinted is the existing tint/gradient (solid under Flat). Plain is the
  theme `surface` (black in OLED). Artwork decodes the standard 600 px cover
  through the shared `coverArtImageProviderFor` source resolver at 96 px
  (`ResizeImage`). Permanent downloaded artwork works offline; connected
  refreshes use the cover revision in the existing cache manager key. The layer
  renders the decoded thumbnail once through a `PictureRecorder` with a
  clamped Gaussian blur (sigma 5 in thumbnail pixels), then draws it with
  `RawImage`/`BoxFit.cover` and medium filtering inside a `RepaintBoundary`.
  There is no live blur or overscale during playback or crossfades. The
  keep-alive `nowPlayingArtworkCacheProvider` coalesces pending preparation
  by source/revision key and keeps a four-entry LRU; eviction and provider
  disposal release cache-owned images, while each mounted/fading layer owns
  a clone until disposal. The app shell watches
  `nowPlayingArtworkPrewarmProvider` on Artwork setting and track/source
  changes, outside the paused player sheet, with background cover-load
  interest. The player keeps its Stack and artwork scope mounted across
  tinted/Artwork/plain changes, retaining body state; the queue has
  neither. The layer lays `NavisColorStyleData.nowPlayingArtworkVeil` over it
  (adaptive: the smallest alpha keeping both `onSurface` and the accent-coloured
  title at 5.0:1 against the shared cover field's usable-cell average (from
  `coverColourFieldProvider((id, revision))`), within dark 0.30-0.80, OLED
  0.72-0.92 so it still reads as OLED, and light 0.30-0.70 so a light cover
  stays visible; fixed 0.68/0.8/0.55 until the average is known) and adds a 0.15 veil over the
  bottom fifth. The previous cover stays until the next one
  decodes, then crossfades over `MotionPolicy.track` (240 ms, 120 ms under
  Reduce Motion; desktop art fades were 180 ms before this shared clock). Cover-id art uses
  the worker's field for its veil; radio/URL art uses the cached average
  computed from the same decoded thumbnail.
  Veil colour changes animate over `MotionPolicy.track` on the standard curve
  (the same skip clock as the cover swap; 120 ms with reduced motion). The higher text-across-cover veil floor of the retired desktop lyrics
  overlay was deleted with it (N5a); N5c can restore it from git.
  The decode listener disposes every received image handle, including stale
  callbacks, and detaches once on success or failure. Failed source keys are
  remembered by the layer and reported after async preparation,
  selecting Tinted without retrying on position rebuilds. A new source or
  revision can resolve again. Flat has no blur, so
  Artwork falls back to the Flat solid tint (OLED + Flat stays black); radio or
  external art uses the same allowed-artwork path as the tint, and with no
  image Artwork falls back to the tinted look. Tint extraction only runs when a
  tint is drawn. While the Artwork layer is shown, the split-layout lyrics
  and right panes paint a translucent veil (`nowPlayingArtworkVeilBase` at
  0.45) instead of an opaque surface so the art stays visible:
  `NowPlayingArtworkLayerScope` (`now_playing_artwork_scope.dart`) is set
  around the Now Playing body and those panes read it through
  `nowPlayingArtworkPanelFill`. Without the layer, and under Flat, they stay
  opaque. The queue and menus never follow the Now Playing background (G4,
  owner 2026-11-12): the phone queue overlay, the embedded queue sheet, the
  wide Now Playing queue panels, popup and MenuAnchor menus, modal sheets
  (`showNavisModalSheet`), Speed & Pitch and the desktop popover all paint the
  plain theme colours, over expanded Now Playing as anywhere else. Dynamic
  Album Color tints them only through the theme, like every other surface.
  Nothing is published from the backdrop to surfaces outside its subtree.
  The adaptive veil keeps `onSurface`,
  `onSurfaceVariant` and the accent title at 5.0:1 within its range. When the
  cap is hit and the title is under 3.0:1, `nowPlayingArtworkAccent` shifts the
  title colour from the accent toward `onSurface` until it reaches 3.0:1
  (delivered through `NowPlayingArtworkLayerScope.accent`) instead of raising
  the veil. In OLED the Tinted
  gradient's top colour is capped at HCT tone 10, and with OLED + Flat the
  Now Playing Background selector notes that Now Playing stays black.
- Density is provided by `NavisDensityScope` (`navis_density_scope.dart`,
  placed in `MaterialApp.builder` from `densityProvider`). List rows read
  `NavisDensityScope.of(context)`; without a scope they are Comfortable.
  Compact: `AdaptiveTrackRow` min height 64→52 and vertical padding 8→4 (an
  explicit `minHeight`/`padding`/`leadingExtent` still wins), track covers
  48→40 (`TrackListTile`, `AdaptiveTrackHeader` leading width follows), library
  playlist rows 48→40 covers with dense `ListTile`, artist list rows 40→36
  covers with dense `ListTile`; Home keeps reading the same value. Row action
  buttons keep their 48 px targets.

- `navis_theme.dart`: `buildLightTheme`, `buildDarkTheme` and
  `buildOledTheme` take the user's seed (or the dynamic album colour) and a
  colour style, get a `ColorScheme` from `buildStyledColorScheme`, and
  delegate to one shared builder. Typography, component themes and theme
  extensions are defined only in that builder. `NavisApp` constructs only the
  active brightness/OLED variant and reuses a per-app eight-entry LRU cache
  (`NavisThemeCache`) keyed by seed, brightness, OLED, style, Flat, Flat areas,
  corners and colour adjustment.
  Unrelated settings rebuilds reuse complete themes; new album seeds build
  only the visible variant, and switching back can reuse a cached theme.
  OLED cards, dialogs and sheets
  take their colours from the scheme's container roles, whose chroma styled
  schemes cap at 2 so they read black-ish. OLED chrome is true black: the
  phone mini player (the Docked strip; the Floating and Compact card is
  `surfaceContainerHighest` with a hairline ring), desktop sidebar and desktop player bar are
  `surface` (`#000000`) with a hairline `outlineVariant` separator like the
  navigation bar, never a tinted container.
- Colour styles (`navis_color_style.dart`, `navis_style_schemes.dart`,
  `navis_color_style_data.dart`) are a second axis next to the theme mode:
  Neutral, Pastel, Immersive and Night each work with Light, Dark, OLED and
  Auto.
  - Stored in `app_settings.color_style` (schema 97) as `neutral`, `pastel`,
    `immersive` or `night`; fresh installs, upgraded rows and resets use
    `neutral`. `colorStyleProvider` resolves it through
    `NavisColorStyle.parse`, which falls back to Neutral while settings load
    or for unknown values.
  - Schema 97 also persists `oled_for_auto`, `night_schedule_enabled`,
    `night_schedule_start_minutes`, `night_schedule_end_minutes` and
    `flat_surfaces`. Fresh installs, upgrades and resets disable all three
    switches and use a 22:00–07:00 Night window; DAO writes clamp minutes to
    0–1439. Targeted updates preserve the other appearance settings.
    `oledForAutoProvider`, `flatSurfacesProvider` and `nightScheduleProvider`
    expose these settings with the same defaults while settings load.
  - `effectiveColorStyleProvider` overrides the user's style with Night inside
    the enabled local-time window, including windows spanning midnight. The
    start is inclusive, the end exclusive, and equal times never activate.
    An overrideable `nowProvider` and a disposable boundary timer, capped at
    fifteen minutes, recheck wall time after suspend without changing the saved
    style. Resume invalidation in `app.dart` remains in place. `app.dart`
    uses this effective style and selects OLED for Auto's dark theme when
    `oledForAuto` is enabled. `flatSurfacesProvider` drives Flat rendering.
  - Schema 119 (`from118To119`, guarded by `_columnExists`) adds
    `app_settings.replay_gain_loudness` (text, default `'normal'`: Settings >
    Playback > Volume > Loudness, `ReplayGainLoudness` quiet / normal / loud /
    custom, unknown values read as normal). The column default moves every
    profile to Normal; the stored `replay_gain_preamp` stays as Custom's offset
    (-6..+8 dB) and is not read for the presets. See "ReplayGain" under the
    playback rules for the rule.
  - Schema 118 (`from117To118`, guarded by `_columnExists`) adds
    `app_settings.queue_end_start_again` (boolean, default true): Settings >
    Playback > Queue > When the queue ends
    (`PlaybackRuntimeSettings.queueEndStartAgain`, read through
    `readRuntimeSettings`). It picks the repeat mode a NEW queue starts with:
    Start again from the top = Repeat All (the default, also for existing
    profiles), Stop = Repeat Off. The single hook is
    `_newQueueModes` (every replace, Android Auto load and in-place mix
    start); the Repeat button, MPRIS, SMTC and Android Auto keep showing the
    real mode, and a per-queue Repeat One or Off does not carry to the next
    queue. Restores (app start, Android Auto resume), `inPlayOrder` reloads and
    clearing the queue keep the mode; radio starts on Repeat Off. Changing the
    setting never touches the queue that is playing.
  - Schema 117 (`from116To117`, guarded by `_columnExists`) adds
    `app_settings.tablet_medium_sidebar` (boolean, default false), once the
    Sidebar on medium screens setting. Retired in 2.0 (S1a): column kept,
    unread; 600-839 dp is always bottom tabs.
  - Schema 115 (`from114To115`, guarded by `_columnExists`) adds
    `app_settings.keep_title_version_visible` (boolean, default true): Settings >
    Interface > Song Titles > Keep Song Versions Visible
    (`updateKeepTitleVersionVisible`). It is not a Look field (it left Looks in
    1.5.2): `AppearanceSnapshot` ignores a saved `keepTitleVersionVisible` key
    and applying a Look never touches the setting.
  - Schema 116 (`from115To116`, guarded by `_columnExists`) added Customize
    Queue and Menus in 1.5.2 dev builds (G3); G4 removed the feature without a
    new migration, so the schema stays 116. `customize_queue_menus`,
    `queue_background` and `menu_background` (and `sheet_style`, schema 114) are
    legacy columns: nothing reads or writes them, no DAO writer or model field
    exists, and `from115To116` still creates them (and maps `sheet_style` once)
    so fresh and upgraded schemas match. The queue and menus use the theme
    everywhere. `AppearanceSnapshot` ignores a saved `customizeQueueAndMenus`,
    `queueBackground`, `menuBackground` or `sheetStyle` key, so an old Look
    still loads and is not Custom because of them, and the diagnostics API
    treats those keys as unknown. Every modal sheet opens through
    `showNavisModalSheet` (`navis_modal_sheet_audit_test.dart`).
  - Schema 113 (`from112To113`, guarded by `_columnExists`) adds the Auto
    theme settings: `auto_theme_source` (`'device'` default or `'schedule'`),
    `auto_dark_start_minutes` (1200) and `auto_dark_end_minutes` (420), plus
    four columns stored ahead of their UI (#461 presets per mode):
    `auto_looks_enabled`, `auto_light_look_id`, `auto_dark_look_id` and
    `auto_looks_applied_mode`. They are top-level settings, not Look fields:
    `AppearanceSnapshot` and `applyAppearanceSnapshot` never carry them.
    `updateAutoTheme` clamps minutes to 0–1439 and ignores an unknown source.
    `effectiveDarkProvider` is null unless the theme mode is Auto; with the
    device source it follows `platformBrightnessProvider` (seeded from the
    platform, updated only by `didChangePlatformBrightness` in `app.dart`),
    with Scheduled it is `NightSchedule.isActiveAt(now)` over the dark window
    (`autoDarkScheduleProvider`) and shares the one-shot boundary timer, capped
    at fifteen minutes, with `effectiveColorStyleProvider`; `app.dart`
    invalidates both on resume. Scheduled passes `ThemeMode.light` or
    `ThemeMode.dark` to `MaterialApp`; following the device keeps
    `ThemeMode.system`. OLED for Auto applies whenever Auto is dark. Night
    Schedule stays a colour-style overlay on top in both sources.
  - Auto presets (#461): `AutoLooksCoordinator` (keep-alive, listened once
    from `app.dart`) applies the Look chosen for Auto's current mode through
    `AppearanceLooksController.apply(id, only: autoLookSnapshot)` when
    `effectiveDarkProvider` reaches a mode other than `auto_looks_applied_mode`
    (then records it), or when the switch turns on or the current mode's choice
    changes. `autoLookSnapshot` drops `autoOwnedLookFields` (theme mode, OLED
    for Auto, Night schedule), so a Look never changes the theme mode. A start
    in the already-applied mode applies nothing, so tweaks last until the next
    switch; None or a deleted Look applies nothing. While the switch is on,
    `matchingAppearanceLookId` ignores those fields too, so an applied Look
    reads as selected rather than Custom. Night Schedule still overrides the
    colour style on top.
  - Schema 99 adds `flat_areas` (integer mask, default 7) and
    `album_art_colored_shade` (boolean, default false) in one guarded upgrade.
    `FlatAreas` is the immutable model value: bit 1 selects surfaces (panels,
    shadows, glows and fade strips), bit 2 selects Now Playing (backgrounds,
    panels and mini player), and bit 4 selects text over artwork (album-card
    captions and album/playlist headers). The mask accepts only 0–7; resets
    restore all areas and disable coloured shade. `flatAreasProvider` and
    `albumArtColoredShadeProvider` expose the defaults while settings load or
    fail. DAO targeted writers preserve unrelated settings; onboarding Finish
    writes these settings only when changed from the entry snapshot.
    `NavisColorStyleData.flat` remains the master switch; `flatSurfaces`,
    `flatNowPlaying` and `flatArtworkText` each combine it with the corresponding
    area. All three theme builders, the theme cache key and setup preview carry
    the mask. With all areas selected, Flat retains its previous behaviour.
    Schema 100 adds `album_art_shade` (boolean, default false); its guarded
    99→100 step enables it for rows with `album_art_colored_shade = 1`, preserving
    existing colour choices. Replaying the step preserves later shade choices.
    `AppSettingsModel.albumArtShade`, `updateAlbumArtShade(enabled:)` and
    `albumArtShadeProvider` carry the parent setting. `albumArtColoredShade`
    remains the independent Use Cover Color flag; disabling Shade retains it.
    `albumTitleShadeModeProvider` exposes `AlbumTitleShade.classic` when Shade
    is off, `dark` when only Shade is on, and `color` when both are on. Loading
    and failed settings resolve to classic; resets disable both flags.
    Onboarding Finish diffs each flag against its entry snapshot, preserving
    concurrent writes to unchanged choices. `SetupHighlight.albumArtShade`
    owns the single 1.5.0 parent tag and retains the `albumArtColoredShade`
    storage key so existing acknowledgements survive.
    The authenticated, clone-gated `/v1/presentation/appearance` endpoint
    returns `flatAreas` as an integer and `albumArtShade` / `albumArtColoredShade` /
    `keepTitleVersionVisible` as booleans; POST validates their types and mask bounds before any targeted
    writes. Either shade flag can be set independently. The same endpoint reads
    and writes the redesign layout settings `nowPlayingLayout`,
    `miniPlayerStyle`, `miniPlayerProgress`, `miniPlayerArtShape` (square/rounded/circle), `desktopSidePanelOpen`,
    `desktopSidePanelTab`, `desktopSidePanelStyle` (docked/floating) and
    `lyricsModeStyle` (`coverStays`/`immersive`) and `nowPlayingTitleAlign` (`center`/`start`; targeted DAO writes; GET returns the model's normalised values).
  - Colour and Brightness tuning (`ColorAdjustment`) layer on every style,
    including Neutral, in Light, Dark and OLED. Vividness and depth are integer
    steps −5…+5, default zero. `buildStyledColorScheme` runs the HCT
    `adjustColorScheme` post-pass after the style recipe. Zero/zero returns the
    original scheme without round-tripping any channels. Vividness multiplies
    accent/fixed/container, surface and outline chroma by `1 + 0.1 × vividness`;
    errors and on-colour text stay unchanged at Tint 0 (except repaired
    container ink), as do pure black and white roles.
    The mud guard covers the same roles as the muddy-band test (containers,
    surfaces, and primary/secondary in dark modes): at tone 24.5–50.5 their
    chroma is capped at 24, but never below the style's own (muted) chroma, so
    every Color step is monotonic and a Brightness-only change leaves the
    accents untouched. Light ink accents and inverse roles are not capped.
    Pure black/white accents remain unchanged by intensity and brightness.
    OLED containers target chroma at most 1.5 to keep decoded RGB chroma
    below 3. Depth moves the surface family and outlineVariant:
    Light +5 lowers tone by 4.5, −5 lifts by 4 (cap 99); Dark ±5 moves tone
    by ∓6 (floor 2). OLED surface, surfaceDim and surfaceContainerLowest stay
    black; the other surface containers move at most ±3 tones (floor 2).
    The Light deeper range is smaller than the initial −7 proposal to preserve
    the existing 3:1 accent contrast on Pastel's highest surface.
  - Accent role contract (all styles and modes):

    | Role | API / scheme colour | Purpose |
    |---|---|---|
    | Solid | `playButtonFill(scheme)` / `onPlayButtonFill(scheme)` | Main Play everywhere; primary/onPrimary under Accent |
    | Tonal | `secondaryContainer` / `onSecondaryContainer`; `tonalControlFill(scheme)` / `onTonalControlFill(scheme)` | Secondary filled controls and selection indicators |
    | Neutral | `surfaceContainerHighest` / `outline` | Inactive tracks, off states and boundaries |
    | Ink | `primary` and readable `onSurfaceVariant` | Plain accent icons and supporting text |

    The scheme builder separates primary/secondary containers from `surface`,
    `surfaceContainer` and `surfaceContainerHigh` by at least 5 tones in Light
    and 4 in Dark/OLED. It targets another 0.6 tone for RGB rounding, and
    compensates on-container ink to keep 4.5:1. The same guard runs after
    tuning. Light Pastel fills use the accent hue at chroma 20 near tone
    82–84, rather than almost-white pink; other Light recipes start at tone
    82 so lowering a gamut-clipped fill does not preserve unnecessarily low
    chroma. Pastel retains its accent/artwork softness caps. Normal filled
    buttons use Material's solid primary defaults in Light Pastel too.
  - Tint runs after intensity and brightness. At Tint 0 it performs no colour
    conversion, so existing adjusted colours retain their exact channels.
    Light page tone interpolates toward `88 + brightness shift`, with a
    floor of 84; page chroma interpolates toward at least 24 at Tint 5,
    independent of the near-grey baseline, with HCT clipping to sRGB. Near
    white, a warm accent hue can shrink the gamut: page tone gains just enough
    headroom (still ≥84) to keep the first Tint step from losing chroma.
    Light follows the accent hue. The Low/Container/High panels progressively
    become 7/5/3 tones lighter than the page, with chroma targets 6/9.6/12;
    Lowest/Bright become near-white. At Tint 5, Highest stays 6 tones below
    paper for inactive controls. Light primary and family ink are deepened as needed
    for 3:1 against every surface role, onSurfaceVariant for 4.5:1 and
    onSurface for 7:1. Dark retains its surface tones and style surface hue,
    targeting chroma 22 while respecting the muddy-band guard. OLED retains
    pure-black surface/Dim/Lowest and caps all other surfaces at chroma 1.5
    before RGB conversion (decoded chroma ≤3).
  - Controls is independent of surface tint. `ColorAdjustment.controls`
    reaches `NavisColorStyleData.controls` and the existing theme-cache key.
    White Controls use opaque white Play/FAB fills and tone-35 accent glyphs
    (≥4.5:1), with secondary fills made by compositing white over `surface` at
    50% in Light (more visible tint) and 80% in Dark/OLED (glyph contrast).
    `controlEdge` supplies an accent hairline at 25% opacity in
    Light, otherwise null. Plain icons retain readable scheme ink.
    The shared builder themes Slider (white track/thumb, inset 2 dp accent
    ring, Highest inactive track), Switch (the on knob is white where that has
    3:1 on the track, else `onPrimary`), NavigationBar, FilledButton,
    selected SegmentedButton/Chip and FAB colours. Flutter's one
    FilledButtonTheme cannot distinguish solid and tonal constructors:
    the UI must route tonal buttons through the tonal API explicitly.
    IconButtonTheme likewise stays shape-only because filling it would
    fill plain IconButtons, and the FAB is always the solid action (Material's
    default is a container). Widgets therefore take the role through
    `NavisColorStyleData.playStyleOf(context)` / `tonalStyleOf(context)` (or
    the `playButtonStyle(scheme)` / `tonalButtonStyle(scheme)` instance
    methods), which return a `ButtonStyle` with the role's fill, glyph and,
    in Light White, the `controlEdge` hairline, disabled states untouched;
    `circular: true` keeps icon buttons round. Routed solid: mini player Play
    (phone, rail and compact), desktop player bar Play (now `IconButton.filled`,
    it was a filled-tonal button), desktop mini player Play, entity Play
    (`EntityActionBar`, labelled and compact), album-card hover Play, You Might
    Like play, the Equalizer save button and the FAB. Routed tonal: Shuffle, every
    `FilledButton.tonal*` and `IconButton.filledTonal`, rail and sub-navigation
    tile selection, the Navigation Bar indicator (theme), the Navbar style
    picker, EQ band chips, the Downloads count badge and the Equalizer quick
    action when open. Spinners inside Play buttons use `onPlayButtonFill`.
    A toggle passes `selected`: on is the tonal fill, off is the neutral role,
    an outlined button without a fill (`outlineVariant`, `onSurfaceVariant`),
    because Material's off container sat within 0.1 contrast of the tonal fill
    on tinted pages and left on and off indistinguishable (Home Liked and
    Downloaded). Kept as they are, because they are status or decoration and
    not controls: notices and EQ banners, artwork placeholders, the New tag,
    download badge, queue-shuffle badge and shortcut-capture highlight.
  - Schema 101 (unreleased) stores `color_vividness`,
    `surface_depth_light`, `surface_depth_dark`, `surface_tint_light` and
    `surface_tint_dark` with zero defaults, `control_color` TEXT (default
    `accent` until schema 135, then `white`; alternative `accent`), plus
    the `appearance_looks` JSON TEXT library (default `[]`) and nullable
    `selected_appearance_look_id`. Tuning presets and their selected id were
    removed from this unshipped schema; Looks are the only appearance preset
    system. Every 100→101 column addition is guarded;
    the branch-only `surface_depth` definition was replaced before shipping.
    `ColorTuning` clamps intensity and both brightness steps to −5…+5,
    and `lightTint` / `darkTint` to 0…5. Its `controls` enum and
    `copyWith` preserve all axes during partial edits. `forMode(dark:)`
    resolves to `ColorAdjustment(vividness, depth, tint, controls)`: Light
    uses light depth/tint; Dark and OLED share dark depth/tint. `app.dart`
    resolves the active variant
    before looking up the existing theme cache. Theme extensions, caption
    workers, memo keys and cover caches still carry only resolved adjustments.
    `colorTuningProvider` exposes persisted tuning (identity while loading or
    failed); `colorTuningPreviewProvider` offers nullable `preview` / `clear`,
    and `effectiveColorTuningProvider` combines preview ?? persisted. Setup
    previews its draft and Finish diffs each tuning axis and Controls, preserving
    concurrent changes to unedited axes. Settings uses the effective colour style for the
    Fine-Tune band, so a scheduled Night window agrees with the rendered app;
    the Night Schedule control still receives the saved style.
  - `ColorTuningController` exposes tuning state, `preview`, `clearPreview`
    and `commit`, sharing the existing settings stream, preview provider and
    targeted DAO writes. It has no preset library or selection state.
    Look names reuse playback's `validatePresetName` in `common/preset_names.dart`
    (trim, nonempty, reserved Default, case-insensitive uniqueness excluding
    the target). Look libraries decode leniently, discarding corrupt records
    and duplicate ids or names. Save returns `PresetResult<AppearanceLook>`;
    update, rename, delete and restore return nullable `PresetFailure`.
  - Storage & Cache's Reset section offers **Delete all presets**. Its destructive
    confirmation clears Looks, Speed & Pitch libraries and selections in one
    `AppSettingsDao.deleteAllPresets` transaction, including retired
    `color_tuning_presets` / `selected_color_tuning_preset_id` columns when
    present in early development databases. Current sound and appearance values
    are preserved; schema 102 is unchanged. The Looks write lane wraps the
    playback persistence lane so pending saves finish before the reset and later
    saves cannot replay an old library. Playback also observes external preset
    writes and preserves explicitly cleared selections at normal speed across
    later appearance saves. Unsupported saved playback presets retain a Delete
    menu action; Normal is built in and cannot be deleted. Delete failures use app notices.
  - Generic `AppSettingsDao.saveSettings` / `SettingsRepository.saveSettings`
    saves omit all Look fields, layout preferences (including legacy grid
    density), the Look library/selection, and Home section order/visibility.
    These settings use targeted writers, so Playback autosave cannot revert
    newer changes from Appearance or Home. The Library artist-view toggle
    uses `updateArtistViewMode`. Playback reset uses targeted playback writers
    and preserves appearance, layout, the Look library and its selection.
  - Looks (`AppearanceLook`, version 1, `AppearanceSnapshot`,
    `AppearanceLooksController`) capture every Appearance setting (nothing on Interface): theme mode, OLED-for-Auto, saved colour style,
    nullable accent seed, dynamic album colour, Night Schedule enable/start/end,
    both album-title shade flags, intensity, both brightness values, both tint
    values and Controls directly, Flat switch and area mask, corner style,
    library/carousel/Now Playing/artist artwork shapes, artwork size, legacy
    grid-column override, density, artist list/grid view, Now Playing
    background, and (NPL1) the Now Playing layout, Title Alignment and Lyrics
    Style (`nowPlayingLayout`, `nowPlayingTitleAlign`, `lyricsModeStyle`;
    #1380 adds `nowPlayingFullCover`, `nowPlayingCardEffect` and
    `nowPlayingPushStatusBar` the same way, so 37 keys in all;
    starters leave them null, so applying a starter never changes them).
    Looks saved before NPL1 lack the three keys and leave them untouched. A
    baseline stored before NPL1 lacks them too, so the controller fills them
    in from the current values once (`completedAppearanceLookBaseline`);
    edits made before that first run are not seen. A saved Look carrying the
    keys applies them in Auto too (they are not Auto-owned): each light/dark
    switch can change the layout. Editing any captured setting makes the picker read Custom;
    the persisted last-chosen Look remains the Update target. Excluded:
    Home section order/visibility,
    page visibility/order and Desktop Navbar (they organize content and
    navigation), and language, saved accent swatches and Home recommendation
    auto-advance (a Look changes how Navis looks, never its language, your
    saved colours or behaviour).
    `capture` records clear flags so a saved automatic accent seed or null
    legacy grid-column override can be restored. JSON decoding is per field:
    missing, unknown or invalid values preserve current settings; explicit null
    clears those two nullable settings. Older version-1 layout keys are read
    again; Looks saved without them leave layout untouched. Matching compares
    only supplied fields, so a partial Look stays selected after application;
    snapshot equality and hashing still compare the exact captured keys/values.
    No JSON migration is required. Unsupported Look versions are discarded.
    `applyAppearanceSnapshot` writes supplied appearance columns in one DAO
    transaction. Decoding silently ignores the retired `tuningPresetId` key;
    captured tuning values always apply. The controller offers `apply`,
    `restore`, `saveAsNew`, `update`, `rename` and `delete`; selection prefers
    the explicitly chosen or persisted Look while its supplied fields match,
    then the first matching Look.
    `apply(id)` returns the complete appearance captured **before** applying
    the Look, or null for an unknown id or failure. The UI can keep that
    snapshot for Undo and pass it to `restore(previous)`. Apply and restore
    update appearance and the derived selected marker in one DAO transaction.
    Restoration includes theme mode, automatic (null) accent seed, null legacy
    grid-column override, every layout setting, tuning value and Controls.
    Undo restores Custom when no Look matches, or re-selects a previously
    matching Look by value.
    Reset restores appearance defaults and retains the Look library.
    Controllers serialize writes and acknowledge the committed row through
    the existing settings watch before publishing results; there is no second
    persistence store.
  - Artwork adaptation scales each style's maximum chroma with vividness and
    shifts its Light/Dark tone window by depth; Neutral only scales chroma.
    Artwork scrims keep their existing recipe and Now Playing retains its OLED
    tint-tone cap. Caption worker messages carry vividness and depth, and the
    existing caption memo and album-card dedupe keys include both values.
    No separate cover cache is introduced. `SetupHighlight.colorTuning`
    uses the stable `colorTuning` key for the 1.5.0 setup registry.
    `/v1/presentation/appearance` accepts/returns `colorVividness` and
    `surfaceDepthLight` / `surfaceDepthDark` (integers −5…+5),
    `surfaceTintLight` / `surfaceTintDark` (integers 0…5) and
    `controlColor` (`accent` / `white`), with the whole request
    validated before DAO writes. Omitting an axis preserves its saved value.
    GET also returns the derived selected Look id and Look library count.
    Clone-only `GET /v1/presentation/looks` lists ids and names;
    `POST /v1/presentation/looks/apply` applies `{"id":"..."}` through the
    production controller, returning 404 for an unknown id.
  - Flat (`flatSurfacesProvider`, `NavisColorStyleData.flat`) is orthogonal to
    theme mode and colour style: it removes depth effects so the style's solid
    colours read stronger. `app.dart` passes it to `buildLightTheme`,
    `buildDarkTheme` and `buildOledTheme`, which record it in the extension and
    make `ColorScheme.shadow`, `ThemeData.shadowColor` and the OLED dialog
    shadow transparent when the surfaces area is selected. The following Flat
    behaviour applies within each selected area: the Home You Might Like
    section (phone, tablet and desktop) draws
    no wash, band, gradient or tint at all and sits directly on the page
    background, with its captions in the normal on-surface colours (the cover
    card's flat-mode shadow rule is unchanged); art-tinted Now Playing is one
    solid colour (adapted tint at `nowPlayingTintAlpha` over `surface`, see
    `nowPlayingSurfaceDecoration`) and plain `surface` when the art tint is
    off; decorative gradients become their solid end colour; hand-drawn drop
    shadows and the seek-preview blur are dropped for opaque container fills.
    Exceptions that stay: OLED + Flat Now Playing is plain
    `surface` (black), never the solid tint (`NavisColorStyleData.oled`, set by
    `buildOledTheme`).
    Widgets gate their own shadows and gradients through
    `NavisColorStyleData.shadows` and `.gradient` with a `FlatArea`, decided by
    the area and never by `colorScheme.shadow` (`.withValues(alpha:)` would turn
    the transparent colour black again). A source guard
    (`test/src/theme/flat_decoration_guard_test.dart`) fails on an ungated one
    that is not listed with a reason. Under the surfaces area slider thumbs cast
    no shadow, Genre and Radio tiles take the darker colour of their pair, and
    the dock card loses its halo and lift and is outlined with `outlineVariant`.
    The mini player also loses its lift under the Now Playing area. The Apple
    adaptive switch is a system control and keeps its own thumb shadow.
    Under the Now Playing area the Full Cover card has no shadow or glow (so
    Card Effect shows nothing) and the Artwork background is not drawn, in the
    player and in the Settings previews. Under Text Over Artwork, album and
    mix cards, the phone album and weekly playlist headers and the desktop
    Home random album write below the clear cover (the Home pager and its
    loading block grow by the caption), and the artist hero drops its text
    shadows.
    Kept deliberately: the shimmer animation; the scroll-edge fade masks
    (lyrics, `quick_panel.dart`, the equaliser band strip; they signal
    scrollable overflow); the colour pickers' gradients; the artist hero scrim
    behind the name (stronger under Text Over Artwork, which has no text
    shadows to help it); in Cover First, the fade under the title that overlaps the
    cover band and the scrim behind the status bar; the system switch; and
    focus/selection styling.
  - Neutral reproduces the original schemes (`tonalSpot` light, `fidelity`
    dark, black OLED overrides) except that dark and OLED primary, secondary
    and tertiary containers in a warm hue (`isWarmHue`, reds through olive)
    in the muddy band are replaced by the same hue at chroma 20; cool hues
    and `errorContainer` retain their Material colours except for the
    primary/secondary tonal distinctness post-pass. Dark and OLED primary is
    the picked accent itself (not Material's pale tone 80) when it has 3:1
    on the surface and highest container and a readable near-black `onPrimary`
    exists; otherwise fidelity's primary stays. Depth surfaces that would drop
    it under 3:1 lift it. The white default is unchanged. The other styles use
    hand-built role tables over HCT instead of Material's fixed tone table.
  - Rules every styled scheme keeps, enforced by
    `test/src/theme/navis_style_schemes_test.dart`: containers and surfaces
    never sit at tone 25–50 with chroma above 24 (the brick-red and olive
    "mud" the `fidelity` scheme produces from saturated covers); dark tones
    rotate yellow hues away from khaki; OLED backgrounds stay `#000000`;
    text and control pairs meet contrast minimums.
  - A seed with almost no chroma (the default white) gets the sea-glass hue
    (190°) in Pastel and Immersive; Night moves accents into the rose-to-amber
    range.
  - The three styles are separated by rule, not taste, and
    `navis_style_schemes_test.dart` enforces it for every seed, mode and style:
    across the key roles (primary, secondary, tertiary, the three containers,
    `surface`, `surfaceContainer`, `surfaceContainerHighest`) Pastel's maximum
    HCT chroma is at most 60% of Immersive's and under 85% of Night's, and its
    artwork-adapted colours (Home wash, captions, Now Playing
    solid) are under 60% of Immersive's.
    - **Pastel** is macaron soft: the seed supplies the hue only. Accent
      chroma is 16 (muted seed) to 24 (vivid seed), 20 for the default white,
      so a neon cover never passes through. Dark and OLED accents sit at tone
      86, light ink at tone 47 (white text keeps 4.5:1, chroma at most 24),
      containers at chroma 12 (dark, tone 30) and 20 (light, tone 82–84),
      surfaces at chroma 6-7: a plum dusk (warm accents sit on
      `pastelDuskHue`) or a faint tinted paper at tone 95 (warm hues shift up
      to 25° toward peach, `pastelPaperHue`). Error is a soft rose
      (chroma 26 dark, 30 light ink) and `success` is a pastel mint
      (chroma 22-24).
    - **Immersive** keeps rich accents (chroma at least 36, dark accents at
      tone 77 so they stay saturated within the sRGB gamut) and deep tinted
      surfaces (dark chroma up to 20).
    - **Night** stays warm and low-blue: hue 15-95, accent chroma 24-40,
      umber surfaces and warm-white text.
    Before this revision Pastel's accents passed the seed's chroma through
    (light ink 42-48, dark accents 26-44 at tone 82) and Immersive's were
    gamut-limited to the same values at tone 82, so a red or blue seed gave
    identical dark accents in both styles.
  - `NavisColorStyleData` (a ThemeExtension) adapts colours sampled from
    artwork for the Home cover wash and the Now Playing tint, sets their veil
    and tint opacity, and supplies the `success` colour. Artwork itself and
    text drawn over artwork are never restyled.
    - `adaptArtColor` follows each style's no-mud logic on dark and OLED
      schemes. Pastel clamps every cover to chroma 13 at tone 88-94 in light
      themes and chroma 12 at tone 26-34 in dark and OLED ones (high-key
      chalk, dusky soft), and rotates warm hues toward its plum dusk
      (`pastelDuskHue`, 60% blend, up to 85% for yellows) so an orange cover
      reads rose or plum, not terracotta. Because Use Cover Color
      captions and the Now Playing tint (and its Flat solid) all derive from
      this colour, they inherit the cap. Immersive keeps the hue but caps warm
      chroma at 22 below tone 35 (wine or mahogany, not brown; yellows still go
      through `mudGuardHue`). Night's umber is intended and unchanged. Neutral
      returns the raw colour.
    - `artworkScrim` is the colour of the black gradients behind white text
      over artwork (artist hero, Home showcase, hero, playlist and album
      cards, the album title shadow): Neutral `#000000`; Pastel a deep plum
      (dusk hue, tone 7, chroma 10); Immersive the accent hue (tone 6, chroma
      12); Night umber (tone 6, chroma 10). Alphas and stops are unchanged and
      text stays white. `ArtworkScrim` (`artwork_scrim.dart`) draws it. The
      former Flat caption-band experiment and its provider were removed.
    - Light styled schemes put `surfaceContainerLow` (bottom sheets, cards),
      `surfaceContainer` (popup menus) and `surfaceContainerHigh` (dialogs)
      3, 5 and 7 tone steps below the tinted paper at Tint 0. Tint progressively
      reverses this ladder to lighter, softer panels.
  - Appearance Colors and onboarding pick a style with `ColorStyleSelector`, whose
    tiles are painted from each style's real scheme (their inner radii follow
    Corner Style); the accent grid fills each swatch with the accent the selected style
    will use (a pastel box under Pastel) and shows the raw seed as a small inner
    dot, so Night's near-identical accents stay distinguishable. Every main
    Play uses the shared solid action API in `NavisColorStyleData`
    (`playButtonFill`/`playStyleOf`). Flat
    also drops the album-card caption fade for a solid `CaptionTint.fill` block, the selected-swatch glow and the
    anchored popover's black shadow.
  - Fine-Tune Colors is one row on Appearance › Colors (`ColorTuningOption` in
    `appearance_options.dart`: title, New tag, a summary subtitle and a
    trailing chevron, like the switch rows beside it) that opens a panel
    (`color_tuning_panel.dart`, `showColorTuningPanel`) through the Speed and
    Pitch shell, `showQuickPanel`: an anchored popover (440 wide, up to 680
    high) on desktop, a sheet capped at 88% on touch layouts, with the title,
    a live summary and Reset pinned. The row's summary is "Default" or the
    steps that are not zero ("Intensity +2 · Brightness +1 · Tint 3 · White
    controls", Brightness and Tint being the mode on screen; with only the
    other mode adjusted, "Light Brightness −3" or "Dark Tint 2"); the panel
    header shows the same summary. Brightness is the opposite of the stored
    depth: the ruler, readout and summary show `−depth`, so + is Lighter and
    − is Deeper while the settings, Looks and diagnostics keep the stored
    depth (+ deeper).
    The panel body is **Intensity** (Muted to Vivid), a **Backgrounds** group
    and a **Controls** group. Backgrounds holds a compact **Light | Dark**
    `SegmentedButton` beside its title and two rulers it drives,
    **Brightness** (Deeper on the left to Lighter on the right, −5…+5) and **Tint** (None to Full,
    0…5, readout "None" at 0, and the − stepper stops there). Controls is an
    **Accent | White** `SegmentedButton` that commits at once, with a note
    saying what White does. Each ruler is a `ColorTuningRulerRow`: the Speed and Pitch `AdjustmentRuler`
    in whole-step mode (`snapStep: 1`, value = the step −5…+5, 64 px a step,
    small ticks every 8 px between steps, the haptics described under the
    ruler below), laid out like the Speed and Pitch row (− stepper, ruler, +
    stepper via the shared `RulerStepButton`, a readout of "Default", "+2",
    "−3", end captions that stay left-to-right in RTL). The
    **Light | Dark** switch picks which mode's Brightness and Tint the rulers
    edit (Dark covers OLED, which shares Dark's values); it starts on the mode
    on screen and changes no value by itself. When it is on the other mode, a
    one-line caption says where the change shows ("Applies in Light mode",
    "Applies in Dark and OLED"). Intensity and Controls are shared by every
    mode.
    Each ruler carries a `RulerBand`: one colour per step (eleven, six for
    Tint), built with
    `buildStyledColorScheme` from a `ColorTuningBasis` (previewed seed, style,
    the mode on screen and whether it is OLED, and whether Dark would be OLED)
    and the other axis, never from the ambient theme, so they hold still while
    the app recolours around them. The ruler paints them as one linear gradient
    with a stop on each step's tick (clipped to the rounded strip, faded at the
    edges, hairline frame; each tick takes the ink of the nearest step).
    Intensity paints `primary` in the mode on screen (its needle is the live
    primary, with `onPrimary` ticks). Brightness paints the selected mode's
    `surface` at depth −step (the lightest swatch is the rightmost), so Light shows paper and Dark its own surfaces, or
    `surfaceContainerHigh` for OLED, where surface stays black. Tint paints the
    same roles at tints 0…5 (the real page background of the selected mode,
    with the current Intensity and Brightness), and under OLED adds the note
    "OLED keeps pure black, so Tint only colors the panels." The Intensity and
    Brightness strips and their keys include the Tint and Controls.
    The host owns the values: `showColorTuningPanel` takes a
    `ValueListenable<ColorTuningBasis>` and a `ValueListenable<ColorTuning>`
    that it keeps, plus `onPreview` (each whole
    step while a ruler moves), `onCommit` (drag release, stepper, keyboard,
    Reset) and `onPreviewEnd` (the panel went away mid-drag). The body keeps
    what it shows, follows the notifier when something else changes the value
    (applying a Look, a failed save restoring the old value) and glides the
    rulers there, and never yanks a ruler mid-gesture for the echo of an
    earlier preview. Reset commits `ColorTuning.none` and is disabled at
    Default. Settings keeps the tuning notifier in step with
    `colorTuningControllerProvider`, maps `onPreview` to
    `ColorTuningController.preview` and `onCommit` to `commit` (a persistence
    failure shows an error notice and the controller restores the saved value),
    and passes `onPreviewEnd: clearPreview`; setup keeps a notifier of its own
    over its draft and writes `colorVividness`, both depths, both tints and
    `controlColor` on every call.
    Settings also feeds the basis from providers (`effectiveColorSchemeSeedProvider`,
    which includes the Dynamic Album Color, `effectiveColorStyleProvider`,
    theme mode and Use OLED When Dark), so the strips, the needle and the
    hint follow the track while the panel is open; setup passes a fixed basis
    built from its draft.
  - The panel adds two one-line `bodySmall` notes. Beside Reset, only where the
    host has Looks (`looksHint`, Settings) and the values are not Default:
    "Save this as part of a Look in Appearance." Under the Intensity captions,
    when the −5 and +5 primaries of the current basis (same depth and mode)
    differ by less than 11 HCT chroma: "Pick an accent color to see
    Intensity." when the seed's own chroma is under `achromaticSeedChroma`
    (8), else "This style is already close to its most colorful here." The
    threshold comes from measuring the spread over hues, seed chromas, styles
    and Light/Dark/OLED: only a colourless seed in Neutral Dark/OLED and
    Pastel Dark in warm hues (about 10) fall below it.
  - Fine-Tune Colors has no preset picker. Its intensity, Light/Dark
    brightness and tint values and Controls are saved as part of Looks. Setup continues to edit its
    draft until Finish.
  - `AdjustmentRuler` (Speed and Pitch and Fine-Tune) draws its focus outline
    only while `FocusManager.highlightMode` is traditional (keyboard), so a
    tap or drag leaves no outline.
  - Looks have one control, `AppearanceLooksOption` (same file), at the top of
    Appearance › Colors above Mode and tagged by
    `SetupHighlight.appearanceLooks`: a heading, a subtitle and a wrapping
    row of choice chips (X1): the four starter Looks (`starterAppearanceLooks`:
    Navis, Paper, Cinema, Evening; code, not storage, names from l10n), then
    the saved Looks, each with a 20 dp two-tone dot (page and accent colour
    from `buildStyledColorScheme` over the Look's snapshot, current settings
    filling missing fields). The selected chip is tonal; starter chips read
    "{name}, starter Look" to assistive tech. Below the chips one row holds a
    "Save Current as New Look" text button at the start and a ⋮ menu
    (`PresetActionsMenu`, shared with `PresetPicker` through `PresetActions`)
    at the end offering Rename and Delete for the shown saved Look; it is
    absent for a starter (the controller refuses to rename or delete them) or
    when nothing is shown. Choosing a Look
    applies it and raises an "Applied {name}" notice with Undo (six seconds,
    `showAppNotice`) that calls `restore` with the snapshot `apply` returned;
    a failed restore shows the existing failure notice. The clone-only apply
    endpoint offers no Undo. With nothing chosen no chip is selected (Custom).
  - **Modified Looks (OW1c).** A Look carries only some keys (starters carry
    few), so "does it still match" cannot see edits to the rest. Applying,
    saving or updating a Look therefore stores a baseline
    (`AppearanceLookBaseline`: the Look id and the full
    `AppearanceSnapshot.capture` of the values then) as one extra
    `{"baseline": {...}}` entry in the existing `appearance_looks` JSON
    (`encodeAppearanceLooks` / `decodeAppearanceLookBaseline`; every Look
    reader skips it, no schema change). The appearance is modified when any
    baseline value differs (`isAppearanceLookModified`; Auto-owned fields
    are skipped in Auto, and an Auto apply drops them from the baseline). A
    modified appearance has no selected chip (`selectedLookId` null) and keeps
    the Look it came from (`originLookId` = the baseline's Look, so it also
    survives restarts); the origin chip reads "{name}*".
    `selected_appearance_look_id` stays set while the values are Custom
    (`storedAppearanceLookId`; Save, Update, Rename, Apply and Undo write it,
    Delete clears it). An install whose Look was applied before baselines
    existed gets one lazily: when the controller sees no active baseline but
    `matchingAppearanceLookId` resolves to a Look, `_ensureBaseline` (a
    microtask after the build or a settings change, inside the write lane,
    idempotent) stores the current settings as that Look's baseline; until
    then the key-carrying `matchingAppearanceLookId` rules decide. Update, Rename, Apply, Save, Delete and Undo keep the baseline in
    step (Undo restores the one it replaced); Delete of the baseline's Look
    drops it, so no bar shows for a deleted Look.
  - `AppearanceLookPill` shows whenever the values are on no Look
    (`selectedLookId` null): a 44 dp pill that `AppearanceLookBarHost` floats,
    centred, 8 dp above the bottom dock (the pane's bottom edge with none) on
    Colors, Layout and Shape. In the two-pane Settings it is centred in the
    options column instead (at most `kSettingsPageMeasure`, less the preview
    column and its gap: `sectionPreviewOptionsWidth`), never across the
    preview. It takes no layout height; the host adds the
    pill's height to the page's bottom padding so the last row scrolls clear
    of it. Dot, the Look's name (ellipsis) and "Unsaved", then Discard (an X,
    confirmed with "Discard changes?", wired to
    `AppearanceLooksController.revert`: it re-applies the stored baseline
    snapshot, so keys the Look does not carry come back too, and keeps that
    baseline; without a baseline for that Look it falls back to `apply`),
    Save and, for a saved Look only, a ⋮ with "Save as New Look…" (name
    prefilled "{name} 2", `nextAppearanceLookName`). The shared
    `presetEditedButtons` draws X and Save (the playback preset picker uses
    it too; the Equalizer editor uses its `presetSaveButtons` core). Narrow windows and large text give the Look name at least 56 dp:
    "Unsaved" goes first, then Save becomes a check icon (tooltip "Save").
    A saved Look's Save writes it and shows a centred "Saved to
    {name}" notice; every save as new (starter copy, Custom, the ⋮ item, the
    Colors row) shows "Saved as {name}" (the notice controller is taken before
    the write, because the pill leaves with the edit). A starter is built in, so its Save is a
    named copy: the name dialog opens prefilled "Paper 2" and saving selects
    the copy. With no Look to come from (Custom, or the Look was deleted, with
    values off the install defaults) the pill reads "Custom" with Save only,
    which opens the name dialog. The Colors "Save Current as New Look" row
    shows only while the pill does not. Nothing shows when the values match a Look again, nor while
    the whole appearance is still the fresh-install defaults with no Look to
    come from (`AppearanceLooksState.atInstallDefaults`, which
    `appearanceLookBarShown` checks): the defaults match no Look, but the
    user has changed nothing to save. NP Layout, Title Align and Lyrics Style
    are Look keys (NPL1) and mark a Look modified.
    Setup does not show Looks (they write settings directly).
  - Decision record:
    [decisions/2026-10-07-colour-styles.md](decisions/2026-10-07-colour-styles.md).
  - Settings › Appearance (`appearance_settings_screen.dart`,
    `AppearanceSettingsScreen({page})`) is a root of three rows, Colors, Layout and
    Shape, each a real route (`/settings/appearance/{colors,layout,shape}`, `AppearancePage`,
    opened by `NavService.openAppearancePage`); the page comes from the
    constructor, never `GoRouterState`. Controls sit under `AppearanceHeading`s
    (`appearance_layout.dart`). **Colors**: eight sections on the section-preview frame: Looks, Theme Mode
    (Mode: Theme Mode, the Auto source and Use Different Presets for Auto, Use
    OLED When Dark in Auto only), Color Style, Accent Color, Dynamic Album Color,
    Fine-Tune Colors, Night Schedule (all drawn by `MiniScreenPreviewStage`: a
    Now Playing card beside a Home strip with album tiles, the user's mini
    player and a nav row, all from the live theme, so every control shows
    through) and Album Art Shade (`AlbumArtShadePreviewStage`: three tiles
    with the real `AlbumCardLabel` captions, crossfading on a toggle). The
    seven Mini screen sections share one surface, so only the label changes.
    **Layout**: four sections on the same preview frame (three on desktop,
    which has no mini player rows): Now Playing (Now Playing Layout, Lyrics
    Style on desktop, Now Playing Background; `NowPlayingLayoutPreviewStage`
    draws a phone schematic of the selected layout over the selected
    background; with the Modern layout stored (`coverFirst`) on touch shells,
    Show Full Cover, Card Effect (Shadow / Glow, only while Full Cover is on)
    and Push Status Bar Down follow Title Alignment, #1380, and the stage
    draws them from the live settings (#1405): Full Cover an inset card with
    the Shadow or a Glow in the sample cover's colour, Push Status Bar Down a
    status strip with the cover band below it, Title Alignment the title bars
    centred or at the start; the three touch-shell options stay off on the
    desktop shell. The seek row is the real `WaveformTrackShape` and
    `PlayheadThumbShape` in a `Slider` on a fixed sample (bar count from
    `kWaveformBarsPhone`) in the chosen Waveform Style, with or without the
    handle, and the plain bar when Waveform Seek Bar is Off
    or Performance Mode is on. Lyrics Style stays unpreviewed: it changes the
    lyrics view, not this schematic), Navigation and Mini Player (phone only for the nav rows; both
    sections share `MiniPlayerPreviewStage`, which on the phone draws the bottom
    as the shell does from the live Nav Bar Style, Nav Bar Labels, Player
    Separation, Mini Player Style and progress: the real `ShellNavBar`, the
    dock's progress painters and `mergedDockSeparation` from
    `mini_dock_card.dart`, and one merged object where the shell merges),
    Density (`DensityRowsPreviewStage`, rows at `NavisDensityData`) and
    Artwork (Artwork Size and Artist View Mode; `GridPreviewStage`). A search
    result into the page scrolls its row below the pinned band
    (`SectionPreviewBand`) and builds every section (`scrollCacheExtent`).
    **Shape**: five sections, each with a preview stage: Corner Style (the
    shared `FullWidthSegments`, which drops the glyphs when three labels and
    glyphs do not fit one line, as at 360 dp), Now
    Playing Art, Library & Carousel Art, Artist Card Art and Flat Surfaces with
    its three area switches revealed while Flat is on. The page is a
    `SectionPreviewScrollView` (`section_preview.dart`): one frame pinned
    under the top bar (188 px stage plus the indicator: a 20 px dash zone on
    phones, the 48 px Material tab strip on wider windows), no band in the
    list. The frame shows the stage of the section `sectionPreviewAt` picks and
    fades to the next (`MotionPolicy.tint`, instant under Reduce Motion;
    sections with the same stage class only change the label). The pure rule:
    a pinned `held` section wins; a page that does not scroll shows the first;
    at the end the last section whose heading has 48 px showing (never above
    the edge rule's); otherwise the last heading at the frame's edge. `held`
    is set by an indicator tap or Enter, by a pointer-down or focus in a
    section only on a non-scrolling page or in the active section, and cleared
    by any scroll that is not its own jump. The indicator is one dash per section
    plus an "n / count" counter on phones (`isPhoneFormFactor && !useDesktopShell`)
    with at most `kMaxSectionDashes` (5) sections, so each dash keeps 44 dp at
    320 dp (48 dp tall hit box; its hover, press and focus ink is a 12 dp pill
    around the dash, never the stage); `TabBar` tabs in every other band (Colors' eight on phones) and a
    list under the column; tapping
    animates the heading to the edge (`MotionPolicy.navigationForward`, a jump
    under Reduce Motion), clamped at the end. Headings are read from layout, so text
    scale and the Flat reveal are covered. Below a 564 px body the same slivers
    render as a plain list. The stages
    (`appearance_preview_stages.dart`) are scroll-agnostic, so later pages and
    the wide layout reuse them. The Flat Now Playing tile gets its tint from
    `NowPlayingBackdrop.previewTint`. `app.dart` sets
    `themeAnimationDuration` to zero under Reduce Motion. Night Schedule
    shows its explanation while off and the time pills while on; with Night as
    the chosen style the switch is locked off and says so. `app.dart` re-checks
    the scheduled style when the app resumes.
  - Settings › Home & Library (`interface_settings_screen.dart`) holds everything
    else: Song Titles (Keep
    Song Versions Visible), Home Sections and Page Visibility, then Language
    last (no navigation style: touch tablets use the fixed 80 px rail; desktop
    Navigation lives on the Desktop page). Each is a section under an
    `AppearanceHeading`. The 18 Home section rows (`_HomeSectionReorder`) fold
    into one collapsed `SettingsCollapsibleGroup` "Show and Order Sections"
    (`buildCollapsed: false`) with an "{n} of {total} shown" count (hidden when
    text is scaled past 1.3x), `n` from `visibleHomeSectionIdsProvider`. No
    search item points inside it, so it needs no `initiallyExpanded`. A
    switched-off section keeps a full-contrast title; only a section waiting
    for a Library page dims and shows its reason. Library Tabs rows are
    `minTileHeight` 80 (the two-line subtitle height).
    Where the pane has a preview column (`SettingsPaneScope.previewColumn`)
    the page is a `SectionPreviewScrollView` of three sections with their own
    stages. Without one (phones, narrow windows) it is a plain list and only
    the Song Titles stage shows, inline in a card under its switch
    (`_InlinePreview`). The stages are `SongTitlesPreviewStage` (a song row whose title is the real
    `MarqueeText`, so it follows `NavisDensityScope.keepTitleVersionOf`),
    `HomeSectionsPreviewStage` (the first two Home shelves, crossfading on a
    hide or reorder; it follows a drop, not a drag) and
    `LibraryPagesPreviewStage` (a mini phone and the page picker, one dash and
    row per visible page). Home, the stage and the settings screen share
    `visibleHomeSectionIdsProvider` (saved order, minus hidden, minus sections
    whose Library page is off, minus Quick Actions) and `homeSectionLabel`;
    the Library picker, its stage and the page reorder share
    `librarySectionLabel`, `librarySectionIcon` and `librarySectionCountProvider`.
    Language, when enabled, ends the last section.
    Page rule: Appearance = `AppearanceSnapshot` fields + Looks + Auto
    sub-options; Interface = everything else, so changing an Interface
    control never flips the selected Look to Custom. Enforced by
    `appearance_controls_audit_test.dart`. `/settings/themes` is a retired
    segment that redirects to `/settings/appearance` (query dropped); library-page deep links
    (`focus=libraryPages`) target `/settings/interface`.
  - Settings search (`settings_search.dart`, field and results in
    `settings_screen.dart`). `SettingsSearchItem` is the one registry: one
    enum value per indexed row, declared with its `page` (plus
    `appearancePage` / `integrationsPage`), `parent` (the section or row it is
    listed under), `gate` (the row that must be on for it to exist), `kind`
    (`row | section | link`) and `availability` (touch dock, lyrics stage).
    The breadcrumb is computed from the parent chain and the page titles
    (`settingsPageTitle`; the separator is `‹` in RTL locales), never written
    by hand. The exhaustive `strings(l10n)` switch returns
    `(title, helper, intents, options, section)`; a record literal needs every
    field, so a new value does not compile until its author writes the title
    and helper keys or an explicit `null`. Titles reuse the row's own ARB
    strings, so a renamed row renames its result; `intents` are the
    `settingsSearchKeywords*` synonyms. Categories come from the index
    screen's `groups`, so platform gating is shared and a row is searchable
    only while its category is listed (a disabled category, such as the
    casting-blocked Equalizer, drops its rows). `settingsSearchEntries`
    builds the index once per locale, platform flags and categories and
    returns it as is until one changes. On the desktop runtime (`mobileData`
    false) `strings(l, desktop: true)` and `path(l, desktop: true)` give the
    desktop wording: the cellular rows sit under Metered Connection, prefetch
    says metered connection, Floating Shape is Mini Player Shape, Now Playing
    Layout and Lyrics Style carry the wide-window note, and Full-Screen Lyrics
    is not listed (the page does not build it either). `searchSettings(query, entries,
    lexicon:)` gives each entry the better of two scores. The whole query
    against title (+0), intents (+8) and path (+12) by `searchFieldScore`
    (`utils/search_text.dart`, shared with the library search and unchanged),
    so exact and prefix names stay first and one missing letter still
    matches. And a cross-field score of 30 plus the cost of each query word:
    filler words (ARB `settingsSearchStopWords`, one list per locale) are
    dropped from a query of two or more words (a query of fillers only
    matches nothing), then every remaining word must hit some field of the
    entry (title 0, intents 8, a word of its concept group in
    `settingsSearchConcepts` 16, helper 20, sheet option 22, path 24, plus 0
    to 3 for exact word, English stem, prefix, compound across words
    ("crossfade" in "Cross-Fade") or one typo for words of 5+ characters).
    Equal scores go to categories, then the shallower entry
    (`SettingsSearchItem.depth`), then the registry order. A hit carries
    `why` (the weakest matched field, its text and the ranges of the typed
    words) for the result row's why-line. Fields are split into words and
    stemmed once per entry; `SettingsSearchLexicon.of(l10n)` parses the two
    ARB strings once per locale. Adding a language means supplying its stop
    words and concepts; stems are English-only.
    A result pushes `AppRoutes.settingsFocus(item, opt:)`
    (`?focus=<item name>[&opt=<key>]`; `focus` values are a deep-link contract
    and are never renamed, `opt` names a generated entry or sheet option);
    `app_router.dart` hands both to the page by constructor (`focus`,
    `focusOpt`), the page wraps its body in `SettingsFocusScope` and each
    indexed row in `SettingsSearchTarget` (or passes `searchItem:` to
    `SettingsChoiceRow`, whose parameter is required-nullable so a caller
    must decide). On first mount the target scrolls the row in (Reduce Motion
    aware) and tints it for 2.5 s, once per scope; targets match `(item, opt)`
    exactly. When no target takes the focus by the first post-frame, the scope
    first drops an unmatched `opt` (landing on the host row), then, for a
    gated-off row that is not built, moves it to the row's `gate`, then the gate's gate, then the `parent` section, and a gate
    landing shows the one-line live-region hint `settingsSearchGateHint`
    under the tinted row. A hit's `opt` (`SettingsSearchHit.opt`) is the
    entry's own sub-key, or the label of the sheet option the query matched
    (never an intent or concept word); the one `open()` in `settings_screen.dart`
    sends it on both the pane and the pushed route. A row that opens a choice
    sheet passes `chooses` to its target (`SettingsChoiceRow` does it from its
    `choices`; the Equalizer preset field maps a preset id, built-in or saved, to its name; Theme mode's intent words win over its option labels, so its hint appears only for queries that match an option label), so an
    `opt` it knows lands on the row with `settingsSearchChooseHint` ("Tap to
    choose X") and the sheet is never opened or a preset applied for the user.
    The option lists of ReplayGain, Cross-Fade mode and Theme mode live once
    in `settings_option_lists.dart`, shared by the row and its search entry.
    A per-device Cast option (`parent == castDevices`) lands on Cast Devices
    with `settingsSearchChooseDeviceHint`; a gate hint wins over a choose hint.
    All three hints share the target's 2.5 s fade (instant under Reduce
    Motion). Phone portrait pins the field at the bottom,
    everything else puts it on top. A result row (`_ResultRow`) is one
    semantics node ("title, path, why, value", hint `settingsSearchOpensHint`)
    with the title, the breadcrumb (two lines; when it overflows,
    `first › … › last`), an accent why-line only for intent, concept, helper
    and option hits (the typed words from the first to the last matched one,
    filler between them kept; title and path hits are already on screen) and,
    on the right, the value of rows `settingsSearchValue` knows (stored
    `AppSettingsModel` fields only; results never toggle) with a chevron, or
    the list icon for a row that opens a choice sheet. From text 1.3 the value
    moves into the breadcrumb line. A query of filler words only
    (`settingsQueryIsFiller`) shows the empty state ("Try Searching For" and
    the six `settingsSearchSuggestions` chips); a query with no match shows
    "Nothing Matches" and the two `settingsSearchNoneSuggestions` chips (there
    is no Show All). A chip fills the field. On every layout a hardware-keyboard
    Enter in the field opens the first hit and Down moves focus to the first
    result row (`_searchResultsFocusNode`). On desktop, Ctrl/Cmd+F
    while the field is on screen (the Settings list root or the two-pane index)
    scrolls the list back to it (keeping the typed text) and focuses it through
    `settingsSearchFocusRequestProvider`; the shell's `openQuickSearch` command
    routes it, behind the usual page-command guards. Under Now Playing, quick
    search or the queue overlay it stays quick search.
    `settings_search_guard_test.dart` mounts
    every page (exhaustive switches over `SettingsPage`, `AppearancePage` and
    `IntegrationsPage`) and finds interactive controls by their semantics
    (tap, toggle, increase or decrease, checked state; app bar excluded): a
    control must sit under a `SettingsSearchTarget` or be on the test's
    reasoned allowlist keyed by page and label (no title-equality escape); an
    allowlist line no control needs fails too. The audit's `search:` field
    ties each audited control to an entry. Cast device settings stay
    allowlisted until the casting lane registers them.

    **Adding a setting.** (1) Add a `SettingsSearchItem` value with its
    `page`, `parent` and `gate`. (2) Fill its `strings()` case, reusing the
    row's own title and subtitle keys, and add a `settingsSearchKeywords<Item>`
    ARB key for synonyms (or `null`). (3) Wrap the row in
    `SettingsSearchTarget`, or pass `searchItem:` to `SettingsChoiceRow`.
    (4) A new page goes into `SettingsPage`, `AppearancePage` or
    `IntegrationsPage` and the guard's switch, which does not compile until it
    is wired; its screen takes `focus` / `focusOpt` and a
    `SettingsFocusScope`. (5) Data-driven families (shortcuts, home sections,
    integrations, EQ presets) need no value. (6) Remove the row's allowlist
    line in the guard, and add a golden query if the function wording matters.
  - Two-pane Settings (`settings_pane.dart`, `SettingsPaneShell` in
    `settings_screen.dart`). `app_router.dart` builds the shell with
    `StatefulShellRoute(navigatorContainerBuilder:)` (the same
    IndexedStack/Offstage/TickerMode container as `.indexedStack`) and wraps only
    the Settings branch's navigator in `SettingsPaneShell`. A nested `ShellRoute`
    was tried and dropped: pushing a Settings page from another tab while Settings
    is mounted put a second match of the nested shell, with the same navigator key,
    in the tree (duplicate GlobalKey). The gate is the window, not the body, so the
    layout does not flip when the sidebar widens or a side panel docks:
    `settingsTwoPane` is desktop windows >= `kSettingsTwoPaneDesktopMin` (950) or
    non-phone touch windows >= `kSettingsTwoPaneTouchMin` (744, the smallest
    iPad portrait) in any orientation, so Android tablets and open foldables get
    two panes too; Split View (678, 507) and phones push full screen pages.
    Geometry follows `settingsPaneLayout(body:, desktopShell:)`. Desktop is
    native: `Row[panel 280 | 24 | navigator | 24]` with the index panel flush
    against the sidebar at full body height, drawn in the sidebar colour
    (`surfaceContainerLow`, `surface` on OLED) with a 1 px `BorderDirectional`
    end hairline; the navigator is wrapped in a theme with `titleSpacing` 24 and
    `centerTitle` false so page titles and option text both start 48 from the
    panel (40 on the Appearance pages, whose rows keep a 16 gutter), with no centring and no
    width cap. Touch keeps the floating index: `Padding(h 32)`
    `Row[280 | 32 | navigator]`. `SettingsPaneScope.pageColumn` is the navigator
    width (desktop body - 328, touch body - 376), `previewColumn` is null (band)
    when the body is under `kSettingsPreviewBandBelow` (1100) or when options
    would drop under `kSettingsOptionsMin` (480) beside a 240 preview, else
    `(pageColumn - 32 - 480)` clamped to 240-360. `/settings` itself shows Playback
    (the index is never drawn twice); index taps and search results `go`
    through `NavService.showSettingsLocation` (the page replaces the open one,
    so no second copy of a page is alive; a result's `focus` on the open page
    reveals through `SettingsFocusScope`; tapping the selected row does nothing),
    and `settingsPageAt` picks the selected row from the top route. The index is
    built once the Settings branch has been shown, not at app start. The navigator
    sits at one tree position for every width, so resizing keeps page state. Pages read `settingsInPane` (first-level
    back arrows go away) and `SettingsPageWidth` (single-column pages are a
    `kSettingsPageMeasure` 720 box, padding included, left-aligned in the pane;
    centred 1040 outside). A Settings page pushed from another tab (cast picker,
    ReplayGain chip) is full width over that tab and Back returns. The section
    preview is a band (full-bleed stage plus a tab strip, no card) in the cases
    above and otherwise a pinned column beside the options, its top level with
    the first option row (`kSectionPreviewColumnTop`); options are at most 720
    wide and the column follows them, so slack falls on the end side. Playback,
    Integrations, Sync, Storage & Cache, Server Information (status hero and
    addresses, then Account) and the Appearance root (Colors and Layout, then
    Shape; one row per column from three) split into fixed 560 wide columns
    (`kSettingsColumnWidth`, `kSettingsColumnGap` 48, start-aligned) from an area
    (page column - 48) of 1168 (two) and `kSettingsThreeColumnsMin` 1900
    (three): `settingsColumnCount`. `SettingsColumns.split` turns the children
    around `SettingsColumnBreak` markers (`columns:` sets, default `{2}`) into n
    columns; a page with no marker set for n falls back to two, and the markers
    are never rendered. Only Playback has hand-picked three-column breaks;
    the others stay two until a real-font check at 2560x1440 shows the tallest
    column within 1.3 x the mean. Each column is a `FocusTraversalGroup`, so Tab
    finishes one before the next; the index is a group of its own, ahead of the
    page. Order and mirroring use `Row`, `EdgeInsetsDirectional` and
    `BorderDirectional`, so right-to-left puts the panel on the right (tested by
    `NavisApp.debugTextDirection`, since the app ships English only).
  - Settings and setup share the option widgets and one `AppearanceOptionSet`
    (`appearance_options.dart`), whose `AppearanceOptionKind` order (OLED,
    Fine-Tune Colors, Night Schedule, Flat Surfaces, Corner Style, Density,
    Now Playing Background) is the relative order in both places; Fine-Tune
    Colors and Night Schedule sit under Color Style in Settings, Night
    Schedule beside Color Style in setup and Fine-Tune Colors under "More
    appearance options". `AppearanceLayout`, an
    inherited widget, gives every shared control its left gutter (16 in
    Settings, 0 in setup) so headings and controls share one edge.
- `navis_tokens.dart`:
  - `NavisSpace` and `NavisRadius` are compile-time spacing and radius
    scales.
  - Corner Style: `NavisCornerStyle` (`rounded` default, `soft`, `square`) is
    persisted in `app_settings.corner_style` (schema 97). The guarded 92→97
    migration defaults existing rows to `rounded`. `SettingsRepository`
    saves it through `updateCornerStyle`; `cornerStyleProvider`
    derives it from `appSettingsProvider`, falling back to `rounded` while
    loading or on error. It is watched in `app.dart` and passed as `corners:`
    to the three theme builders. `NavisShapeData` (a ThemeExtension,
    `NavisShapeData.of(context)`) carries the xs..xl radii and the control
    (button/chip/indicator) corner; component themes and
    `NavisTokens.panelRadius` (the style's `xl`) are built from it, and
    every style sets explicit component shapes so a Corner Style switch
    interpolates real shapes (a null shape would lerp through a square one and
    snap). `rounded` (labelled "Pill" in the UI; the stored key stays
    `rounded`) encodes the shapes Material renders today: stadium buttons,
    segmented buttons, icon buttons and navigation indicators, a 16 px FAB, a
    28 px dialog and 28 px top sheet corners, and the 4 px `menuTheme`; only
    `snackBarTheme` stays unset. `NavisShapeData.lerp` interpolates the radii
    and the `scaled()` mapping (`softWeight`/`squareWeight`). Soft is distinct
    from Pill: 14 px rounded-rectangle controls (not pills), `xl` 32 for
    dialogs and sheets and 1.5x steps elsewhere; Square uses 4 px controls.
    Soft and Square also theme `menuTheme` (md) and `snackBarTheme` (sm); play, shuffle, transport and mini-player buttons pass
    `NavisShapeData.circularIconButtonStyle` (or `CircleBorder`) to stay round. Artwork keeps following Artwork Shape. Users choose it in Settings › Appearance › Shape
    (first, via `CornerStyleOption`) and on the
    setup Appearance step under "More appearance options". The setup preview
    theme uses the draft's color style, Flat Surfaces and Corner Style.
    Screens read radii through `NavisShapeData.of(context)` (named steps,
    `controlAll` for badges/tags, `scaled(n)` for one-off literals that must
    stay identical in `rounded`); circles, dots, drag handles, skeletons and
    painter internals keep fixed radii.
  - `NavisTokens` is a ThemeExtension for theme-dependent values: sidebar width,
    panel elevation, hover opacity, and colour roles `ColorScheme` lacks: the quiet
    warning container and the `success` foreground for completed or
    confirmed states. Read it with `NavisTokens.of(context)`.
  - Artwork radii follow the user's Appearance shape settings, not these
    scales. `artwork_shape.dart` maps a setting (`square`, `rounded`,
    `circle`) and the artwork's rendered size to corners with
    `artworkBorderRadius`: rounded is 4 below 40 px, 8 below 96 px and 12
    otherwise, so row thumbnails and cards share one look. `ArtworkShapeRole`
    names the setting a surface follows (Artwork Shape for album, song and
    playlist art, Cover Shape (`nowPlayingArtShape`, Now Playing only), Floating Shape (the Mini Player Art Shape column)
    (`miniPlayerArtShape`, the mini player's cover and card in every style and
    the desktop Mini Player window), Artist Card Shape), and
    `artworkShapeProvider(role)` reads it. `CoverArtImage(shape: role)`
    shapes itself from its width and height; surfaces that clip or decorate
    the artwork themselves (cards, Hero covers, playlist mosaics, the mini
    player's radio and remote art, empty artwork slots) call
    `artworkBorderRadius` with their own size. Full-bleed headers and the
    full-screen cover viewer stay unshaped. Art inside a rounded, clipping
    container (Quick Picks, Jump Back In) is square and flush to
    the container's start, top and bottom edges (the container's clip draws
    the outer corners, the inner edge stays square), as a start slot as tall
    as the container and as wide as a fixed cap. The art is square at the
    default text size (Quick Picks, Jump Back In) and centre-cropped when larger text makes the
    container taller (`FlushArtRow`, or Quick Picks' slot); standalone art follows Artwork
    Shape or Artist Card Shape. Before 1.4.1 most rows, the
    queue, the players and Now Playing song covers ignored these settings.
- `motion_policy.dart`: owns every duration, including the reduced-motion
  zero values.
- `dynamic_accent_provider.dart`: samples the current artwork to reseed the
  scheme when dynamic album colour is enabled. Both it and Now Playing prewarm
  use `artworkColorScheme`: decode, Material's 112px scaling and RGBA readback
  stay on the UI isolate; `Isolate.run` quantizes the raw pixel ints to 128
  colours and scores the seed, then the UI isolate builds the scheme with
  the requested brightness and variant. Decoded dimensions are checked before
  scaling can truncate an edge to zero. Extremely thin artwork keeps the default
  tint/theme seed; loading retains its five-second timeout and extraction errors
  stay best-effort. Caption tints use the separate `CoverColourWorker` path.
  `DynamicAccentColorCache` shares one in-flight extraction per source, and
  `dynamicAccentNextPrefetchProvider` (watched by the app root) resolves the
  next queue item's cover into it once the current seed is ready (same
  offline/metered rule as the audio next-song prefetch; none for the last item
  of a shuffled repeat-all queue), so a normal track change starts the theme
  fade from a cached seed. The Now Playing tint
  is a separate extraction (768px image, current brightness, tonal-spot
  variant) and is not derived from this seed. `NavisColorStyleData.lerp` fades
  `accentHue` along the shortest hue arc; its discrete fields switch at 0.5.
- Custom accent labels use `settings/domain/color_namer.dart`: nearest CIE76
  colour in CIELAB (sRGB D65), ignoring alpha, with lazily cached table Lab
  values. The MIT meodai/color-names table is generated from the pinned
  filtered CSV; see `tool/data/color_names/README.md` for regeneration.
- Fonts: the bundled Inter variable font (`assets/fonts/`, SIL OFL 1.1,
  licence registered in `app_licenses.dart`). Scripts Inter lacks use the
  platform's per-glyph fallback.
- Bundled licence registration: `main.dart` calls `registerBundledLicenses`
  from `app_licenses.dart`. Inter, AutoEq and color-names appear on every
  platform; mimalloc appears on Linux and Rust crate notices on Windows. The
  Rust notice generator matches upstream licence files without case sensitivity
  and supplies tracked SPDX full-text templates for missing files, preserving
  Cargo authors for MIT attribution. Every crate references full licence text.
  Windows, Linux and macOS register the bundled libmpv/FFmpeg source offer and
  full LGPL-2.1 text (macOS has its own notice,
  `assets/licenses/libmpv-macos-NOTICE.txt`, which links the SOURCES.md on R2).
  All three release bundles use LGPL builds. About supplies the
  Porthorion copyright line.
- Guard: `test/src/theme/design_token_guard_test.dart` ratchets literal radii,
  font sizes and colours per file outside `lib/src/theme/`.
- Decision record:
  [decisions/2026-09-30-design-foundation.md](decisions/2026-09-30-design-foundation.md).

Shared utility ownership: `utils/semver.dart` parses and compares release cores
for changelog/setup discovery and update selection, accepting leading `v`,
build and label suffixes. `captionContrast` owns WCAG contrast maths for
captions, veils and theme brand roles (the latter compare raw RGB as before).
`NightSchedule` owns Dart schedule defaults; Drift table defaults retain their
SQL literals. `NavisShapeData.xl` owns panel radii, including desktop panels and
anchored popovers; `NavisTokens` no longer duplicates that shape value.

### Home rhythm (2.0)

- **Groups:** `HomeSectionIds.groupOf` puts each section in one of five
  groups (pick up, discover, yours, browse, lately). `_HomeScreenState`
  spaces visible sections 32 apart within a group and 48 where the group
  changes; the first shown section keeps the header spacing.
- **Empty sections hide:** a `_HomeSection` whose loaded data is empty
  (including under the Liked/Downloaded filters) renders nothing and takes
  no gap. Loading keeps its shimmer slot; errors keep Retry. A quiet footer
  ("More shelves appear as you listen.") ends the page.
- **Header:** touch Home is one row: the sync logo (pull progress and
  refresh ring), an icon-only Instant Radio button (state tooltip, spinner while starting),
  and the Liked and Downloaded toggles (plain icons, accent-coloured when on). Desktop keeps its brand row.

### Home: You Might Like

`you_might_like_widgets.dart` (a part of `home_screen.dart`) renders the
recommendation showcase.

**Where the albums come from.** `homeRandomAlbumShowcaseProvider` shows Smart
picks first and fills the row (cap 12) from the earlier algorithm, which stays
unchanged and runs as `_homeRandomAlbumShowcaseFallbackProvider` (liked
discovery, server random, local shuffle). Smart picks apply only to the plain
row (not Liked, Downloaded or offline) and only when qualified: the weekly
ListenBrainz playlists feature and the `listenbrainz.smartYouMightLike`
integration feature (Integrations > ListenBrainz, on when its key is absent)
are on, the token is valid and at least `smartYmlMinPicks` (6) albums, library
and remote together, survive filtering.
`homeSmartYouMightLikeAlbumsProvider` reads only local data, so Home never
waits for the network on it. The pure `pickSmartYouMightLikeAlbums`
(`features/home/domain/smart_you_might_like.dart`) takes the cached
weekly-exploration then weekly-jams tracks and groups them by release MBID
(a track's `image` counts only when it is a UUID), else by
`normalizeMetadataKeepingEdition(artist + album)`. Each group maps to a
library album (the album of the song the weekly cache already matched, then
`albums.releaseMbid`, then the normalized name), and groups on one album add
up. The score is the number of recommended tracks; ties go to the earlier
track. Starred albums, albums with a starred song and albums with
`playCount >= 3 x songCount` drop out as already known. Groups with no library
album are kept as `unmatched` (one group when the same album appears with and
without a release MBID). The result persists as one extra `listenbrainz_weekly_cache` row (source patch
`smart-you-might-like`, no schema change; the weekly loader ignores it) keyed
by each weekly row's playlist id, matched count and fetch time plus the last
library sync, so a new week, a rematch or a sync recomputes it.

**Remote picks.** When the active server row has `remote_catalogue_seen`,
Search's Show Remote Results is on and the Deezer service switch allows it,
`homeSmartYouMightLikeAlbumsProvider` starts (unawaited, one run per build,
cancelled when the build is disposed) a background resolution of the unmatched groups: one
`DeezerCatalog.searchAlbums("artist album")` at a time (background priority,
no quota retries), accepted only when
`matchDeezerAlbum` finds an equal normalized artist and album (editions kept
apart), otherwise dropped. Hits become `ext-deezer-album-<id>` albums
(`HomeRandomShowcaseAlbum.fromSmartRemote`, `isExternal`, so cards carry the
Remote chip and open the server's remote album with its name for the page's
search). Answers, misses included, are written into the same cache row
(`remote`, per group key, carried across recomputes) so Deezer is asked once
per group, and only while the row still holds the run's key; a failed or
cancelled search stops the run for a retry at the next rebuild. The
provider rebuilds when a run lands; Home never waits for Deezer. There is no
cap: `rankSmartYmlPicks` orders library and remote picks together by
recommendation strength (library first on a tie). Turning Show Remote Results
off hides cached remote picks again.

**Liked discovery never blocks Home.** The earlier algorithm's liked-song
discovery (`getSimilarSongs`) runs in the background behind
`_likedDiscoveryCacheProvider` (in memory, per signed-in server): Home serves
the last discovery, or the server-random and local fallbacks when there is
none yet, and the row rebuilds when a refresh for the current shuffle seed
finishes with enough results.

**Phones: a left-aligned shelf.** Every phone view shows it: any
non-desktop window with a shortest side under 600 dp
(`AdaptiveContext.isPhoneFormFactor`: portrait, landscape, car displays and
split-screen views, though a landscape width is classed as a tablet). The
first card lines up with the section title in every one of them. It shows
~220 px cards (capped at 42% of the screen height) starting at the 16 px page
inset, 12 px apart, with the next card peeking. Each card has its title,
artist and "year • songs" (or playlist source credit) below it
(`_ShowcaseCaption`, the same three fixed-height lines) and its own Play
button; there are no page dots, no neighbour scale or dimming and no colour
wash (`showcaseBackdrop` is false). Paging, loop, auto-advance and the
height rules below are unchanged (in landscape the cover is 42% of the screen
height, so 164 px at 390 dp tall). Real tablets (shortest side >= 600 dp) keep
the cover flow below; the desktop pager is separate. The cover radius follows
the cover-art shape setting.

**Tablets: a focused cover flow.**
- **Cover size:** square and uncropped, 62% of the width, capped at 260 px
  (300–320 px on tablets) and at 42% of the screen height so landscape
  still fits.
- **Neighbours:** the page controller's viewport fraction is derived from
  that size so neighbours peek. Their scale and opacity follow the page
  offset continuously.
- **Play:** only the focused cover shows Play (phones: every card), which calls
  `playAlbumById` in `album_context_menu.dart`. ListenBrainz picks open
  their weekly playlist instead.
- **Info panel:** `_ShowcaseInfoPanel` under the carousel crossfades the
  title (tap to open), the artist, and a line such as "2023 • 12 songs".
  Albums carry no reason line (2.0); ListenBrainz and Deezer playlists keep
  their source credit.
- **Height is script-independent:** the panel is always three
  `_ShowcaseLine`s (artist line reserved even when empty), each a one-line
  `Text` in a `SizedBox` of its style's line height with a forced strut
  (`StrutStyle.fromTextStyle(..., forceStrutHeight: true)`), so Japanese or
  Arabic fallback-font metrics cannot make the section taller than Latin.
  The desktop pager's height is fixed by `_heroHeightFor`. Under Flat the
  section has no background at all on any layout (see "Flat" above).

**Desktop:** the art, track list and cover strip are unchanged. The panel
header adds the same reason line and a compact Play/Shuffle pair.

**Colour wash (`_ShowcaseColourWash`, both layouts):**
- `coverColourFieldProvider` returns a cover's 3×3 colour grid from the
  app-wide `CoverColourSampler` (see "Cover colour sampling" below). It only
  reads a cover that is already on the device and retries a missing one a few
  times (1, 2, 4 s) while the wash is watching it.
- `CoverColourFieldPainter` draws the grid as a vertex-coloured mesh
  (`Canvas.drawVertices`). The GPU shades it smoothly at any width, where a
  stretched thumbnail pixelates on wide displays. The mesh overscans its box
  and is clipped to it.
- A veil of the page colour covers it (lighter in light themes and on
  desktop), so it needs no offscreen layer while idle.
- Changing covers interpolates the nine colours over 400 ms; reduced motion
  switches instantly.

**Album card captions.** The shade plumbing exposes three tiers through
`albumTitleShadeModeProvider` (`settings/domain/album_title_shade.dart`):
classic (Shade off, the default) is `_DarkShadeLabel` (key
`albumCardDarkShade`): white text over a see-through `ArtworkScrim` (the style's
`artworkScrim`, as on the artist hero) that keeps the whole cover visible; dark
(Album Art Shade on, Use Cover Color off) is `_OverlayFadeLabel` with
`stagedFade` in the page colour, darkened by 35% black in dark themes, the same
shape as the colour shade (a short fade, then solid under the text); color
(both on) is that shade tinted from the cover through `_CoverTintLabel`, with
fill and text adjusted for 4.5:1 contrast. Classic and dark require no cover
sampling. Settings › Appearance › Colors and setup show
Album Art Shade (New tag) with an indented Use Cover Color switch revealed by
`AppearanceSubOptionReveal` while Shade is on; both are disabled with a note
under Flat text over artwork. An album title is never more than one line:
`MarqueeText` (`marquee_text.dart`) is a plain `Text` when it fits, otherwise it
rests ~1.75 s, scrolls to the end at 35 px/s, rests ~0.8 s and snaps back, with
one `AnimationController` inside a `RepaintBoundary`. It runs only while
visible (`TickerMode` plus `VisibilityDetector`) and exposes the full title as
its semantics label. Whenever it is not moving (`active: false`, reduced motion
through `MotionPolicy`, the start pause, after the last of `passes`) a truncated
title shows its still form: `splitTitleVersion` (`metadata_normalization.dart`)
splits the last trailing `(…)`, `[…]`, full-width or ` - ` qualifier off the
title, the base is ellipsised and the version kept whole on the same line
("Long Song Na… (Radio Edit)"), so edits of one song stay distinguishable. A
credit (`isTitleCredit`: `feat.`/`ft.`, `From …`, `with …`, `prod. …`) is never
pinned, and neither is a version over 55% of the width: the whole title gets one
plain ellipsis, so base and version are never both ellipsised. Settings >
Interface > Keep Song Versions Visible (default on; `keepTitleVersionVisible`,
`keepTitleVersionVisibleProvider`) turns the version rule off: the still form is
then always one plain ellipsis (`Text`, one or two lines). `app.dart` carries the
flag in `NavisDensityScope.keepTitleVersion` and `MarqueeText` reads it with
`NavisDensityScope.keepTitleVersionOf` (true when no scope, as in tests); the
scrolling itself is unchanged.
Track rows (`AdaptiveTrackRow`) draw the selected highlight (and ripple) square
when the row is within 16 px of the window width minus the safe-area padding (edge to edge; phone Home
song lists are flush like Library since FP1-H6) and rounded (`mdAll`) when inset (rail, panes, Downloads).
They make the title active only while the row is
hovered (loops; `TrackRowEmphasisScope.hovered`) or playing (2 passes) on
desktop and tablets; phone rows never scroll (two-line titles), and the
wide artist and album cells only while hovered; the compact secondary
"Artist · Album" line and subtitles stay single-line ellipsis. Player
surfaces always scroll a truncated title a few times per track, then rest in
the still form: 2 passes on the phone mini player, the desktop player bar, the
desktop Mini Player, the tablet bottom strip, the lyrics headers and the wide
panel header, 3 on the Now Playing single artist and album lines, while the
Now Playing title repeats (`passes` null: rest, travel, rest) for as long as
Now Playing is visible, still muted by `TickerMode`, `VisibilityDetector` and
reduced motion (the multi-link and folded artist rows hold several tap targets
and stay ellipsised, and the Now Playing line keeps its `titleStrut`/`artistStrut` and
centring). The mini players' and the desktop bar's artist lines are still
form only (`active: false`), except on desktop, where one `MouseRegion` (`_PointerHover`) per surface makes the title
loop and the artist scroll while the pointer is over the text. A new track,
or the pointer leaving, restarts the pass count. The Home random-album name
loops like album cards. A hovered or
looping title never settles `pumpAndSettle`, and `test/flutter_test_config.dart` zeroes the
`VisibilityDetector` debounce so tests leave no pending timer. The Home
Recently added / Frequent carousel card is `AlbumCardContent`, the raw-field
body that `AlbumCard` wraps, so it shares `AlbumCardLabel` and
`AlbumCardCaptionLayout` and follows the same tiers (its former hard-coded dark scrim is now the opt-in dark tier; the
default is the page fade like every other Home album carousel), and its shelf
adds `albumCardExtraHeight` under Flat. `CoverReadyScope` is the shared cover
readiness tracker for both cards. With Flat text over artwork
(`NavisColorStyleData.flatArtworkText`)
the caption moves below an unobstructed cover (`AlbumCardCaptionLayout`, key
`albumCardCaptionBelow`) and nothing is sampled. In that layout every host
reserves `albumCardExtraHeight` (one title line and one subtitle line, measured
at the ambient text scale) under its square cover: `ResponsiveContentSliverGrid` (`mainAxisExtent`), the Home New
releases and local album shelves, the artist page's missing-albums shelf, the
Library liked-albums shelf and the By Year pairs (which size themselves). The
phone album and weekly playlist headers likewise show the art with no fade or
overlaid title under Flat text over artwork and put the title at the top of the
content under it.

**Cover colour sampling (`cover_colour_sampler.dart`).** Shared by this wash
and the cover-tinted album-card caption (Album Art Shade with Use Cover Color). Until the
tint is known, and for cards without a cover-art id (including external album
cards), the caption falls back to the page-background fade and scheme text
colours. Cards remain square in grids and rails unless the caption sits below
the art. Each caption has its own
`RepaintBoundary`; a lone tint on an idle list fades in, while bursts and
arrivals during scrolling apply instantly. Sampling is built so that scrolling
never pays for it:
- *Sampling gate.* `AlbumCard` passes `CoverArtImage.onImageReady` to its
  `AlbumCardLabel` as `coverReady`, so a card samples only after the same
  visibility and load-window logic that loads its artwork has shown the
  cover. `CoverArtImageReadyNotification` also carries whether the bounded
  image resolved synchronously, through regular and hero covers. A synchronous
  memory hit requests its tint on the next event turn without the settle delay,
  while the list is idle. Other arrivals wait `kCoverTintSettleDelay` (150 ms)
  built and idle before requesting. The existing `isScrollingNotifier` cancels
  that one-shot wait when scrolling starts and schedules it when scrolling
  stops; there is no per-card polling timer. Flutter's deferred-loading recommendation remains
  a final check before sampling. Cards that fly past never request. Known
  colours are read synchronously from `peekCoverColourField` on the first frame.
- *Local files only.* `decodeLocalCoverColour` reads the permanent artwork
  store file or the rolling-cache file (`getFileFromCache`) and decodes it
  natively at 24 px (`ImmutableBuffer.fromFilePath`, `ImageDescriptor`,
  `targetWidth/Height`). The decode bypasses `PaintingBinding.imageCache`, so
  tiny tint images never evict real artwork. Remote cache lookup tries the
  sizes the showcase actually loads: 600 px for album cards/heroes, 480/420
  px for playlist mosaics, then 96 px for the mini-cover strip. It never
  fetches; a cover not on the device yields null. A nonzero revision samples
  only that revision's remote cache key, so an older permanent copy cannot
  be recorded as the refreshed artwork.
- *Off the UI isolate.* `CoverColourWorker` (`cover_colour_worker.dart`) is a
  long-lived worker isolate, started on first use
  (`coverColourWorkerProvider`; tests inject `InlineCoverColourWorker`). The
  UI isolate only hands it the 2 KB RGBA buffer and receives plain ints. It
  does the pixel averaging, the `captionTintFor` maths (HCT conversions and
  tone search) and all persistence: read, merge, trim to 5000, encode and
  atomic write of the colour file, debounced 2 s. A card derives its tint
  through `resolveCaptionTint` (memoised in `caption_tint_resolver.dart`),
  during dependency/widget changes and field subscription callbacks. Build
  only renders the applied tint. Each applied tint resets its instant/fade
  decision; queued results stay behind the frame dispatcher. Memo and card
  dedupe keys contain only sampled ARGB, colour style and darkness; these are the only arguments
  sent to the worker. Track-driven accent hue changes reuse the tint.
- *Burst control.* Results reach cards through `FrameBudgetDispatcher`
  (`frame_budget_dispatcher.dart`): at most three tint repaints start per
  frame, the rest follow on later frames. A throwing callback rearms remaining
  work in `finally`, while Flutter still reports the exception. A card also
  never starts sampling
  while its list is scrolling at all (`isScrollingNotifier`) or Flutter
  recommends deferred loading.
- *Bounded scheduling.* Each request tracks interest on a dedicated
  `CoverArtLoadCoordinator` (`coverColourLoadCoordinatorProvider`, two active
  slots, no critical reserve) under the key `tint:<cover cache key>`, then
  acquires a slot. A decode still queued when its last card is gone is
  cancelled by the coordinator's stale-interest logic. A separate instance is
  used because the artwork coordinator's slots also gate real artwork
  downloads, which tint decodes must never delay. Caption requests are visible;
  You Might Like meshes and Now Playing artwork backdrops use
  `backgroundCoverColourFieldProvider` on the same sampler. At most one
  background decode occupies the two slots, leaving room for a caption.
  Requests for one cover and revision share one decode, promoted by caption
  interest when queued. Missing-art retry counts are scoped to request priority.
- *Persistent cache.* Fields resolve from the memory LRU (512), then from
  the worker's copy of `cover_colour_fields.bin` in the application support
  directory (newest 5000 entries), then by decoding. The newest 512 entries
  warm the memory LRU when the store opens. A file, not a Drift table: the
  data is a disposable cache that needs no queries, relations or migration.
  The file records a hash of the server URL and user name (never
  credentials); another account reads as empty. Opening another scope also
  clears the session-long worker map and pending dirty state before loading;
  only fresh same-scope entries merge. The sampler resets the memory LRU and
  its missing-art retry counts when the account changes. NCF2 stores the sampled
  artwork
  revision alongside each field; NCF1 files load with revision zero and are
  upgraded on the next save.
- *Lazy artwork refresh.* The provider takes `(coverId, revision)`, while
  memory and disk retain one field per cover id. Album cards and the Home
  album showcase pass the existing `coverArtRevision` from library metadata
  to both artwork and sampling. A revision bump refreshes only when a visible
  caller requests that cover, through the same settle/scroll gate, two-slot
  coordinator, worker and frame-budgeted caption dispatcher. Unshown covers
  do no work. The old field and derived caption tint remain visible until
  their replacements are ready; an older in-flight decode cannot overwrite
  a newer cached revision. Unchanged revisions reuse the field without file
  stats or image decoding. URL-only external album cards have no Subsonic
  cover id/revision and retain the existing caption fallback.

Paging, auto-advance and the test/diagnostics keys
`home-random-hero-carousel(-page-N)` are unchanged. The hero's items and
Trending Now are described in "Deezer on Home".

### Changelog and What's New (`lib/src/features/changelog/`)

**Data.** `changelog_data.dart` is a `const` list of `ChangelogVersion`s,
newest first. It has no imports, so it is the single source for the app and
for `tool/generate_release_notes.dart`, which renders the release notes (the manifest `notes` field, and the Forgejo release body with `--forgejo`)
through `release_notes_markdown.dart`.
- Every `x.y.0` release is major (`isMajor`) and shows as `1.4`
  (`displayVersion`).
- A release can carry `released` (`YYYY-MM-DD`), `codename`, `summary`,
  `highlights` and `iconAsset` (SVG or PNG under `assets/changelog/`).
- `ChangelogReleaseCover` draws a release like album art and follows the
  cover-shape preference. It paints the release's asset as a single-colour
  glyph (`BlendMode.srcIn`) in `onPrimary` on `primary`, so one file suits
  both brightnesses and every accent. When there is no asset or it fails to
  load, it draws a typographic cover: the version set large on `primary`.
- Highlight icons are a `ChangelogHighlightIcon` enum, mapped to Material
  icons in `changelog_style.dart`, so the data file needs no Flutter import.
- `ChangelogEntry.platforms` (a set of `ChangelogPlatform`; empty means all)
  limits an entry to some platforms, and `appliesTo` is the one relevance
  check. The app (`changelogPlatformProvider`, overridable in tests) lists
  relevant entries, folds the rest behind "N changes for other platforms"
  (open, with no toggle, when nothing is relevant) and counts only relevant
  ones everywhere: the Home card, the release header and the release rows
  (`releaseMeta` takes the platform). The Home card is hidden when a release
  has no relevant entries and no curated highlights. The release notes group
  platform entries under `####` platform headings in each section.
- `changelog_data_test.dart` enforces valid, descending versions and dates,
  3–5 highlights for majors from 1.2.0 on, that icon files exist and that no
  entry text starts with a platform prefix or an "On desktop," lead-in.

**Home card (`ChangelogDiscoveryCard`, drawn in `HomeNoticeCard`).** It is
inline and non-blocking (design-ux-audit D5). `changelogToShowProvider` calls
`resolveChangelogDiscovery`: it returns nothing once the running version is
recorded in `changelog_seen_version.txt` (Application Support), otherwise the
running release plus the newest *major* in the unseen range (last seen,
current]. So a jump from 1.3.1 to 1.4.1 still features 1.4.
- It is a flat row styled like a library row.
- With a featured major: a 48 px cover, "Meet Navis 1.4 “Navi”", and one plain
  line naming up to three highlights ("…and 2 more").
- Patch only: "Updated to Navis 1.4.1" and its number of changes.
- Tapping opens `/settings/about/changelog?version=<featured or current>`.
  Opening or dismissing records the running version as seen.

**Changelog screen (`/settings/about/changelog`).** A flat Settings page in
the shared Settings grammar (section headings, hairlines, no cards).
- `ChangelogReleaseHeader`: a 56 px cover beside the codename (or "Navis
  1.4"), "Navis 1.4" and "Sep 30, 2026 • 90 changes". Patches have no cover.
- `ChangelogHighlightList`: an `AppearanceHeading` and track-style rows (icon,
  title, one line), in two columns in the desktop rail layout.
- `ChangelogTypeChips` (under the header; All, New, Improved, Fixed, each with
  its count; keys `changelogFilter-<all|type>`) filter everything below. The
  Highlights carry no type, so they hide while a chip is active and return on
  All.
- `ChangelogReleaseDetails`: an "All Changes" heading, then one `ChangelogEntryTile` per change: a type tag ("NEW"), the text, a
  hairline between entries. The `changelogSection-<v>-<type>` sections stay;
  fixes past five sit behind "Show N more fixes" (All view only).
- `ChangelogReleaseRow`: a flat release row, a 48 px cover for majors and an
  empty slot for patches so they sit under their major.
- Phones and the Settings pane show the focused release (the `version` query
  parameter, else the newest) in one `SettingsPageWidth` column, then
  "Earlier Releases" rows; tapping one shows it in place. A patch adds a
  "Part of Navis 1.4 “Navi”" row that shows its major.
- Only a desktop shell outside the Settings pane keeps the release rows in a
  rail beside the selected release.

### Common Widgets (`lib/src/common_widgets/`)

Reusable UI components used across features:

- **Media Display**
  - `cover_art_image.dart` - Album/artist cover art with caching
  - `hero_cover_art.dart` - The album page's cover (source of the artwork
    viewer's zoom Hero) and `buildCoverArtHeroTag`
  - `track_list_tile.dart` - Playback-aware track list item
  - `song_playback_indicator.dart` - Shared current/loading row state, marker,
    tint, and semantics
  - `album_card.dart` - Album grid card
  - `artist_card.dart` - Artist list/grid card
  - `confirm_dialog.dart` - `showConfirmDialog` (Cancel/confirm alert with
    optional destructive styling and confirm key) and `confirmRemoveDownload`

- **Player UI**
  - `expandable_player_sheet.dart` - Mini player ↔ now playing transition
  - `mini_dock_card.dart` - Phone mini player card styles (geometry, radius,
    `MiniDockCard` surface)
  - `lyrics_display_widget.dart` - Synced/unsynced lyrics display

- **State Widgets**
  - `empty_state.dart` - Empty state with icon and message
  - `error_state.dart` - Error state with retry
  - `async_body.dart` - Loading, error-with-Retry and data body for an `AsyncValue`
  - `shimmer_placeholder.dart` - Loading skeleton
  - `loading_indicator.dart` - Progress indicator

Small in-memory caches with a fixed capacity use `BoundedLruMap`
(`lib/src/utils/bounded_lru_map.dart`, optional eviction callback for disposing
values) instead of hand-rolling `remove(keys.first)` eviction.

- **Actions**
  - `navis_haptics.dart`, `navis_switch.dart`, `navis_refresh_indicator.dart` -
    the haptics vocabulary, switches that use it, and the shared pull-to-refresh
    (see "Haptics vocabulary")
  - `star_button.dart` - Star/unstar action
  - `context_menu.dart` - Bottom sheet context menu
  - `preset_picker.dart` - `PresetPicker` (menu pill plus save, update, rename
    and delete menu over any named presets) and `TextEntryDialog`

### Haptics vocabulary

Every kind of action has one named haptic in `NavisHaptics`
(`common_widgets/navis_haptics.dart`); new code calls it and never
`HapticFeedback` directly. Android plays the richest constant the device has
through `View.performHapticFeedback` (`HapticKinds.kt`, channel
`com.navis.app/haptics`, which honours the system touch-feedback setting); a
device without the constant, or a missing channel (cached after one failed
call), gets the Flutter primitive in the last column. iOS plays a native
feedback per kind through the same channel (`ios/Runner/HapticKinds.swift`,
registered in `AppDelegate.swift`; the pure `HapticKinds.spec(for:)` maps a
kind to a `UIImpactFeedbackGenerator` style and intensity, the
`UISelectionFeedbackGenerator` (`tick`) or a `UINotificationFeedbackGenerator`
(`confirm` success, `reject` error), and an unknown kind is a light impact;
`ios/RunnerTests/HapticKindsTests.swift` covers it). The Settings → Haptics
gate stays in Dart, before the call. Desktop is silent, so shared widgets call the helper without
platform checks, and mouse-only controls get no haptics.
`AdjustmentRuler` and `RulerStepButton` keep their own tuned primitives, the
reference feel for `tick` and `firm`, but check `NavisHaptics.allows` first.

Every helper takes the `HapticCategory` of its call site as its first argument
and plays only when Settings → Haptics allows it (phones and tablets; the page
is hidden and its route redirects on desktop). Each category has a
stored bit: Player Gestures (1), Playback Buttons (2), Sliders & Rulers (4),
Switches & Steppers (8), Lists & Menus (16), Likes & Alerts (32), Notifications
(64; the switch is hidden off Android, which alone posts download
notifications). Notifications plays no haptic: Android fixes a channel's vibration once
it exists, so `NotificationBootstrap` creates a vibration-free `downloads_quiet`
twin of `downloads`, and `DownloadNotifier.channelId` posts progress, complete
and failed notifications on it whenever `NavisHaptics.allows(notifications)` is
false (master or category off). Library-scan and playback channels never
vibrate. The master
and the categories live in two `app_settings` columns added by schema 112
(`from111To112`): `haptics_enabled` (default on) and `haptics_disabled` (mask of
switched-off bits, default 0, so every profile starts with everything on and a
later category starts on). Both are written only by `setHapticsEnabled` and
`setHapticCategoryEnabled` (an atomic bit write), never by `saveSettings`. The
master off keeps the category bits. `NavisApp.initState` listens to
`appSettingsProvider` and pushes `HapticsPrefs` into the static
`NavisHaptics.prefs`; a loading or error state keeps the last prefs, so an error
never turns vibration back on. The master tile plays its own click through
`NavisHaptics.masterToggle`, which ignores the prefs. Turning Switches &
Steppers back on is silent, because it is still off when its own click is
evaluated. Diagnostics: `GET/POST /v1/presentation/haptics`.

Framework haptics bypass `NavisHaptics`, so they are switched off at the source:
`withLongPressHaptic` plays the gated `longPress` (Lists & Menus) and every
`InkWell`, `InkResponse` or `ListTile` that owns a long press sets
`enableFeedback: false` (`AdaptiveTrackRow`, `AlbumCard` and both `ArtistCard`
variants do it once for all their callers, so callers pass their callback
through unwrapped). `NavisTheme` sets `TooltipThemeData(enableFeedback: false)`:
the tooltip long-press vibration is off app-wide. `enableFeedback: false` also
drops the Android touch sound on those tiles. Source guard tests keep
`HapticFeedback.` out of `lib/` except `navis_haptics.dart` and the ruler, and
fail when an `InkWell`, `InkResponse` or `ListTile` in `lib/` sets `onLongPress`
without `enableFeedback: false`.

Known limits: framework haptics that Navis cannot reach still vibrate with the
master switch off on Android: Flutter's own time-picker vibration (the night
schedule) and the text-field long-press selection (and its handles). On iOS the
`CupertinoSwitch` that `.adaptive` switches become plays its own light impact.
The Android touch sound is dropped on tiles with a long press.

| Action | Category | Helper | Android constant (API) | Fallback | Where |
|---|---|---|---|---|---|
| Switch on / off | Switches & Steppers (the shuffle toggle: Playback Buttons) | `toggle(on)` | TOGGLE_ON / TOGGLE_OFF (34) | light / selection | `NavisSwitchListTile`, `NavisSwitch`; shuffle toggle |
| Play / Pause | Playback Buttons | `press` / `release` | VIRTUAL_KEY / VIRTUAL_KEY_RELEASE (27) | light / selection | `togglePlayPause`, Now Playing art tap |
| Skip | Playback Buttons (art and mini player swipes: Player Gestures) | `firm` | KEYBOARD_TAP | medium | transport, mini player buttons and swipe, art swipe |
| Repeat step, rating star, seek landing, EQ gain per dB | Playback Buttons (repeat), Likes & Alerts (rating), Sliders & Rulers (seek, EQ) | `tick` | CLOCK_TICK | selection | transport, `RatingWidget`, seek bar, EQ graph |
| 0 dB crossing on the EQ graph | Sliders & Rulers | `firm` | KEYBOARD_TAP | medium | `EqGraphEditor` |
| Pick an EQ band | Sliders & Rulers | `contextClick` | CONTEXT_CLICK (23) | selection | `EqGraphEditor` |
| Like / unlike | Likes & Alerts | `confirm` / `tick` | CONFIRM (30) / CLOCK_TICK | light / selection | `StarButton`, Now Playing, mini player |
| Any tap that shows the "Not available for remote tracks" notice (hearts, menus, rows); swipe-remove commit | Likes & Alerts (swipe-remove commit: Lists & Menus) | `reject` | REJECT (30) | heavy | `showRemoteSourceActionUnavailable`, queue row |
| Download started, copy, refresh finished | Likes & Alerts (pull-to-refresh finished: Lists & Menus) | `confirm` | CONFIRM (30) | light | download icon, album title copy, `NavisRefreshIndicator` |
| Pull to refresh | Lists & Menus | `frequentTick` at each quarter, `thresholdOn` / `thresholdOff` at the trigger | SEGMENT_FREQUENT_TICK, GESTURE_THRESHOLD_ACTIVATE / DEACTIVATE (34) | selection / medium / selection | `NavisRefreshIndicator` (every `RefreshIndicator`) |
| Swipe-to-remove dismiss point (45% of the row) | Lists & Menus | `thresholdOn` / `thresholdOff` | as above | medium / selection | `QueueTrackRow` |
| Reorder pick-up / drop; sheet settle | Lists & Menus (sheet settle, mini player expand and queue open/close: Player Gestures) | `dragStart` / `dragEnd` | DRAG_START (34) / GESTURE_END (30) | medium / light | every reorderable list, `ExpandablePlayerSheet`, mini player expand (tap or drag), `PlayerOverlayController` (queue open, Back on the queue), `_QueueOverlayState._dismiss` (button, scrim, drag, scroll pull) |
| Long-press menu | Lists & Menus | `longPress` | LONG_PRESS | heavy | album, artist and track rows |

Silent by design: scrolling, navigation taps, continuous volume and seek
drags, text fields, notices and background events.
`NavisRefreshIndicator` measures the pull exactly as `RefreshIndicator` does
(a quarter of the viewport arms it), ticks at 25, 50 and 75 percent, clicks at
the trigger as long as letting go would refresh (it clicks off the moment the
pull drops below it), and re-clicks only after backing off 6 percent of it.
It tracks finger drags only, so a spring-back is silent, and stays quiet while
the indicator finishes after a refresh.

### Hero Animation Pattern

Album tiles (Library, Home, Search, artist and genre pages) are plain
`CoverArtImage`s: opening an album does not fly the cover. Every layout opens
`AlbumDetailScreen` through the album route, which is always a composed-page
fade (`buildSlideFadePage(fadeOnly: true)`): 180 ms `MotionPolicy.surface` on
Android and desktop. On iOS every route built by `buildSlideFadePage` is a
Cupertino route (`_IosPage`, edge-swipe back included) whose durations follow the
page's `reduceMotion` flag; one page type serves both settings, so toggling
Reduce Motion with a page open keeps its state. Reduced motion is immediate on
Android, desktop and iOS. `NavService.openAlbumDetail` carries no
route request.

The header arrives with a short rise instead: `_HeaderRise` in
`album_detail_screen.dart` fades and lifts the title/artist block (order 0) and
the action row (order 1) by 12 px as the route animation runs forward. It is
latched once the route completes (or when the header is first built on an
already completed route, as with late data), so pop and the iOS back swipe never
move it. Its widget structure never changes, so the header keeps its state, and
reduced motion needs no case: those routes have no duration.

`HeroCoverArt` stays for the album page's own cover. The cover-art viewer
(`showCoverArtViewer`) zooms from it with a Hero tagged
`buildCoverArtHeroTag(context: 'album_detail', entityId: albumId)`; the shuttle
preserves the source image's cache size and clipping shape for both push and
pop. Tags follow `cover_art_{context}_{entityId-or-coverArtId}`; use an
immutable entity ID whenever one is available so shared or missing cover art
cannot create duplicate tags. No tile uses the `album_detail` context.

`CoverArtImage` applies the same aspect-preserving decode bounds to cached-file
and admitted network artwork. Ordinary thumbnails retain the existing 2× layout
budget (falling back to the requested size); hero source, flight and destination
retain their shared requested-size budget. Small source images are not upscaled
at decode time. Network rendering uses the existing `OctoImage` renderer with a
bounded `CachedNetworkImageProvider`, and returns its decoded child directly:
rebuilding an `Image` from the unresized provider would bypass the bound. URL,
disk-cache identity, load admission, clipping and provenance remain independent
of the memory decode size. `octo_image` is an explicit dependency at its existing
locked version; this introduces no new renderer or package version.

### System bars (edge to edge)

`main.dart` enables `SystemUiMode.edgeToEdge` and sets `kNavisOverlayStyle`
(`theme/navis_theme.dart`): transparent status and navigation bars, no divider
and `systemNavigationBarContrastEnforced: false`, so 3-button navigation shows
the app's backdrop instead of Android's scrim. `SystemUiOverlayStyle.light`
must not be used on its own: its navigation bar is solid black. The artwork
app bars (Home weekly detail, album detail) use `kNavisOverlayStyle`, and
`MaterialApp.builder` wraps the app in an `AnnotatedRegion` with
`navisSystemBarStyle(theme brightness)`: transparent bars with dark icons in
light themes and light icons otherwise. Flutter reads the navigation fields
from the region under the bottom edge and the status fields from the top one,
so a page's own app bar still decides the status icons.
The Android `NormalTheme` also sets a transparent `navigationBarColor` for the
frames before Flutter draws.

### Expandable Player Sheet

The `ExpandablePlayerSheet` widget (`common_widgets/expandable_player_sheet.dart`)
handles the phone mini player ↔ Now Playing transition. Desktop, rail and wide
layouts do not use it. Rail-mode Now Playing (>= 840 px, not compact-wide)
is a window-level layer instead: the shell body `Stack` holds it (and the
queue overlay above it) after the phone sheet, so it covers the rail and the
dock edge to edge. The rail is then ignored, excluded from focus and from
semantics while it is expanded (`railCovered`); collapsing it returns keyboard
focus to the control that opened it (`_restoreFocusTo`; touch users keep no
restore).

Sheet motion. A tap on the mini player opens in `MotionPolicy.surfaceOpen`
(300 ms) and closes in `surfaceClose` (240 ms) on `Easing.standard`; a drag
release keeps the velocity fling. Reduce Motion makes the tap instant. The
sheet publishes its progress (`ExpandablePlayerSheet.progressOf`) and Now
Playing keys its entrance to it (`nowPlayingEntranceAt`,
`NowPlayingEntrance`): the cover fades in place right after the mini player is gone
(`edgeFade`, full by half way), then the title block, the transport and the
action row rise in turn. The entrance only wraps the phone
sheet and sheet-hosted tablet widths (classicWide in a sheet, 760-839 wide);
the rail host, desktop stage and compact-wide have none. A collapsed sheet
is excluded from focus (`ExcludeFocus` while progress is 0). Track changes
(button, swipe and auto-advance) all run one clock, `MotionPolicy.track`: the
cover and the title swap in place (the cover scales 0.98 to 1 and the title
rises 8 px; opacity only under Reduce Motion), and the cover now really
crossfades (it swapped instantly before). The boundary "nothing there" cue is a
2% scale pulse, never sideways travel. The Play button presses to 0.96 over
`MotionPolicy.feedback`. The fullscreen lyrics route has zero duration under
Reduce Motion.
On a touch window of at least 1200 px that is wider than tall, the queue button
opens the 400 px side panel beside this layer instead of the floating queue
panel (see Queue and Info side panel).

Touch Now Playing from 760 px of body width up is the Classic layout
(`nowPlayingWideGeometry`, `now_playing_wide_layout.dart`, a pure function of
the body size): **side** (cover left of a 440-520 px controls column, both
centred, from an aspect of 1.25 when the cover stays at least 380 px) or
**stack** (cover above a column capped at 560 px). The side panel's 400 px
shrinks the body and so flips side to stack with no motion. The controls column
is centred text on a 7-slot grid (`nowPlayingSlotWidths`: 48 48 48 72 48 48
48); the secondary row sits on slots 1/3/5/7 and radio puts EQ, Play and Stop
on 1/4/7. It never scrolls (a scroll view would take the swipe-down drag); at
extreme text it only scales down. Swipe up opens the queue. Desktop runtime
keeps the split and standard forms.

On phone and tablet (not the desktop runtime or compact-wide) a top bar sits
above the body: the drag handle at the centre, the cast button at the end, and
on the rail host the collapse chevron at the start (mirrored in right-to-left).
While casting the cast button is the same icon button with an accent glow and
no device name (`NowPlayingCastAction`, reusing `CastButton`; the name lives in
the tooltip and semantics label, there is no pill above the cover). The bar is 56 dp tall when it
holds the cast button or chevron and 18 dp otherwise. Cast leaves the action
row wherever the top bar shows it; compact-wide and the desktop layouts keep it
in the row.

The portrait phone mini player strip (`_MiniPlayerStrip`) has no
Previous/Next buttons, so the title gets the room. The phone-landscape and wide
(>= 960 px) strips (`showSkipButtons`) keep them, hidden for radio as before. No
strip shows a Remote tag, so a remote song keeps the same two-line height. Every
strip also swipes: left skips to the next song, right to the previous one (a
flick over 300 px/s, or a drag of 56 px counted after touch slop; none for
radio). Previous and Next stay available to screen readers as semantics custom
actions. Where Play directly follows the text (the portrait phone strip, and
radio on any strip) a 12 dp gap keeps the title and artist clear of the button.

- **Panel.** The full player stays mounted but hidden (`Offstage`, tickers off)
  while collapsed, so opening is instant. A layout delegate places it: its top
  edge starts at the mini player's top edge and moves to the top of the sheet.
  The drag maps finger delta to progress over that measured travel, with
  `DragStartBehavior.down`, so the edge stays under the finger. The panel is an
  opaque `RepaintBoundary` with no opacity layer and takes hits wherever it is
  visible.
- **Nav Bar Style rows (#1325).** Settings > Appearance > Layout > Navigation holds
  Nav Bar Style (`navBarStyle`: Floating, Docked; #1418), Nav Bar Labels
  (`floatingNavLabels`: Icon Only, Labels, Classic) and Hide on
  Scroll (`navHideOnScroll`). All exist only on the phone bottom-nav shell
  (`showsNavBarStyleRow`, search availability `phoneNav`); they are not in Looks.
  `common_widgets/nav_bar_style.dart` holds the pure geometry (`navBarGeometry`:
  Floating 64 dp, 12 dp from the sides and 8 dp above the gesture inset, 52 dp
  Icon Only alone; Docked full width, 56 dp with Labels or Classic, 48 dp Icon
  Only, no separation line) and `routing/shell_nav_bar.dart` builds the
  bar from it. Classic is `onlyShowSelected`: icons, with the label of the
  current page only (Labels is `alwaysShow`, Icon Only `alwaysHide` plus a dot).
  `from136To137` rewrote the old styles: capsule to Floating, Slim to Docked
  with Labels, Icon Only to Docked with Icon Only. The phone page runs under the bar (`_ScrollUnderInset` takes the bar
  height plus the dock slot); Floating Shape sets the Floating bar's corners. The
  shell hides the bar paint-only, never relaying out the page or changing
  `_BottomNavInset`: the keyboard (`_KeyboardUp`) hides it at once and a
  `UserScrollNotification` listener (vertical axis only, Hide on Scroll on, not
  with `accessibleNavigation`) drives one local `AnimationController`
  (`_navHide`, 200 ms, instant under `MotionPolicy.reduceMotion`) that
  `_BottomNavReveal` merges with the player sheet progress and
  `ExpandablePlayerSheet.bottomInsetGiven` uses to drop the collapsed mini
  player to the gesture floor. Only the Docked bar slides down on scroll. The
  Floating bar stays put and fades while its capsule closes into its own bottom
  edge (`ShellNavBar.collapse` clips it), so no icon or label paints outside the
  capsule. A location change (tab, push, pop), expanding the
  player, the setting going off and reaching the page top show the bar again.
  Android 3-button navigation (#1406): the system bar is transparent, so under
  every phone bar the shell paints a page-colour band
  (`_ThreeButtonBand`, `scaffoldBackgroundColor`) exactly the bottom
  `viewPadding` high, between the page and the Floating bar/player; the Docked
  bar paints its own inset over it while shown, so the band is what shows when
  Hide on Scroll tucks it. `threeButtonBandHeight` (nav_bar_style.dart)
  detects it: Android and `viewPadding.bottom` >= 32 dp (3-button bar 40 to
  48 dp; 2-button and gesture handle 24 dp). The gesture inset is not used: it
  includes mandatory system gestures (48 dp in 3-button and 2-button). iOS and
  desktop get no band; tablets and rail layouts never ask (no Floating bar).
- **Player Separation (#1325, schema 134).** `playerSeparation` (`none` default,
  `divider`, `plate`; column `player_separation`, `from133To134`) sets how the merged
  nav bar and mini player divide their two rows. Its row sits under Nav Bar Style and
  exists only where the merge holds: phone bottom-nav shell, Floating nav
  and a Floating or Compact mini player (#1389; `showsPlayerSeparationRow`, one gate next to
  `showsNavBarStyleRow`; search availability `playerMerge`). Layout only, not in
  Looks.
- **Merged nav and mini player (#1325).** On a phone with the Floating nav and
  a Floating or Compact mini player (#1389), `app_shell.dart` draws one surface
  (`_MergedDockSurface`): the player row (64 dp Floating, 56 dp Compact, from
  `miniDockGeometry(style, merged: true)`) above the nav row, split by `playerSeparation`. The layout
  holds with nothing playing, where the surface is the nav-only capsule. The shell
  owns `_dockPresence` (0..1, written by `_SlideUpPlayerTransition`) and the page
  slot, veil and notices follow it. Hide on Scroll (`_navHide`) tucks the nav row and
  keeps the player row at the object's bottom (with nothing playing the capsule
  collapses to nothing where it is); the keyboard hides the whole object;
  Reduce Motion makes arrival, departure and tuck instant. Tablet and desktop keep
  the split bar and strip.
- **Lyrics follow seeking (schema 139).** `PlaybackLyricsContent` takes Now
  Playing's scrub listenable: during a drag the synced view shows the drag
  target (jumping, over any manual-scroll hold). After release it shows
  `pendingSeekPosition`, then the target until playback reports that line (at
  most 1 s after the seek lands), so it never flicks back; a drag that ends
  without a seek returns at once. `AppSettingsModel.lyricFollowSeeking`
  (`lyric_follow_seeking`, default on, `from138To139`) turns it off. With it
  on, lyrics shown beside the cover (stage, split panel) are the only copy of
  the line: the scrub veil shows the time alone and the stage strip has no
  bubble. Surfaces without a seek bar are unchanged.
- **Large Seek Time (schema 141).** With lyrics open in place of the cover,
  `NowPlayingSeekTime` (`now_playing_scrub_veil.dart`) fades the title, artist
  and album block out and the drag target in, in the same box; release fades
  back (instant under Reduce Motion). The time is hidden from semantics, the
  title is not. `AppSettingsModel.largeSeekTime` (`large_seek_time`, default
  on, `from140To141`) turns it off. Where the cover shows (the split panel,
  the stage with room for it) the scrub veil already shows the time. The
  Cover Stays stage in header mode (cover side under 240: a narrow or short
  window, desktop or touch tablet) has no cover, so its title block takes the
  time the same way; never two large times at once. The immersive stage has
  neither this block nor a veiled cover and shows no large time.
- **Lyric line while seeking (#1422, schema 138).** The synced lyric line at
  the drag position shows under the seek time while scrubbing.
  `AppSettingsModel.lyricWhileSeeking` (`lyric_while_seeking`, default on,
  added by `from137To138`) is the row Settings > Playback > Lyrics > Show Lyric
  Line While Seeking (also on desktop; searchable as `lyricWhileSeeking`,
  saved by the Playback autosave, in the diagnostics `playback-settings` read
  and toggle). `lyricsActiveLine` (next to `lyricsActiveLinePosition`, which
  it builds on) returns the active `LyricLine`; `watchScrubLyric`
  (`scrub_lyric_line.dart`) resolves the lyric for a song and position and
  draws nothing for the setting off, loading or failed lyrics, instrumental
  songs and unsynced lyrics; a gap line or the intro is a dim music note.
  `ScrubLyricLine` is variant B: up to two lines at 17 sp w600, the height of
  two lines reserved, a 130 ms cross-fade (`MotionPolicy.scrubLine`, instant
  under reduced motion). The scrub veil (every layout, the Modern band and the
  desktop stage) shows it under the 112 sp time via `songId`. Bars with no
  veil show a `ScrubReadoutBubble` (time and line) over the thumb, placed by
  `ScrubBubbleAnchor` in the `Overlay` so the bar's height does not change and
  the bubble stays inside the window: the desktop player bar (only with a line
  to show), the desktop Mini Player (always the time, as it had no readout)
  and the lyrics-mode strip. The phone Mini Player cannot scrub.
- **White controls by default (#1374, schema 135).** `control_color` now
  defaults to `white` (`NavisControlColor.parse` falls back to it; Accent is
  opt-in). `from134To135` runs `UPDATE app_settings SET control_color = 'white'
  WHERE control_color = 'accent'` once, because a stored `accent` cannot tell
  "never chose" from "chose Accent". The Controls choice (White | Accent) is the
  `controlColorSelector` row in Settings > Appearance > Colors (Accent Color
  band) and in setup's more options, searchable as `controlColor`; Fine-Tune
  Colors no longer shows it, and its summary and Reset leave it alone. The
  Looks presets keep their explicit control colours.
- **Nav Bar Labels (#1325, schema 134; both styles since #1418, schema 137).**
  `floatingNavLabels` (`labels` default, `icons`, `classic`; column
  `floating_nav_labels`, added by `from133To134`, the name predates Docked) picks
  what the tabs show. `navBarGeometry(style, iconsOnly:, merged:)`: Floating bar
  64 dp with Labels or Classic, 52 dp Icon Only alone, 48 dp as the merged nav row
  (object 64 + 48 = 112, tabs keep 48 dp targets); Docked 56 dp, 48 dp Icon Only.
  The row shows for both styles on a phone (`showsNavBarStyleRow`). Layout only,
  not in Looks.
- **Dock card (`MiniDockStyle`).** `miniPlayerStyle` (Settings > Appearance >
  Layout > Mini Player Style, phone and tablet form factors) picks the
  portrait phone and tablet strip's look; every other strip stays as before. `common_widgets/mini_dock_card.dart` holds the pure
  geometry: Floating is a 64 px card (48 px cover) 12 px from the sides and 8
  px above the navigation bar, Compact a 56 px card (40 px cover, title line,
  no heart, 48 px hit targets), Docked the 64 px full-width flat strip. Settings
  shows Floating | Compact | Docked (#1393); the stored key is `floating`,
  `compact` or `docked`. Docked does not go with the Floating phone
  bar (it looks incomplete over it). Storage keeps the chosen value;
  `AppSettingsModel.miniPlayerStyleFor` resolves it where it is drawn (shell,
  Settings, previews, settings search): where `showsNavBarStyleRow` holds (the
  phone bottom-nav shell) with `navBarStyle` `floating`, a `docked` choice draws
  `floating` and the option is disabled with the reason. Tablets, desktop and
  the side-strip layout have no such bar and draw Docked; a foldable switches
  as its layout changes. Docked Compact left the choice in 2.0 (schema 130,
  `from129To130`, also rewrote the then-retired `docked` to `floating`: that
  migration is history, users re-pick Docked; `AppSettingsModel.
  miniPlayerStyleFromStored` and the Look decoder map a stored `dockedCompact`
  to `compact`). The desktop, rail and compact-wide strips are always flat
  `MiniDockStyle.docked`. Docked is never merged with the nav bar (the merge
  gate is Floating nav + Floating/Compact), sits on the bar, has no veil or halo,
  and every Mini Player Progress style applies to it (Player Separation is
  hidden). On the phone bar the page runs behind the strip and the bar like it
  does for the cards (`_ScrollUnderInset` reports strip + bar + gesture inset as
  bottom padding, no reserve row), so Hide on Scroll is paint only: the strip
  drops with the bar, rests its controls on the gesture inset (home bar) and
  `_DockedTuckFill` grows its fill down to the screen edge; the page is not laid
  out again. Notices rest 8 above the strip in both states. Schema 130
  also adds `nav_bar_style` (`floating` default, `docked`; schema 137 rewrote the
  original `capsule`, `slim`, `iconOnly`) and
  `nav_hide_on_scroll` (off); the diagnostics API reads and writes both. The card
  radius is the cover's own radius plus the 8 px inset, so it follows Mini
  Player Art Shape and stays concentric. Floating cards have a slot (76 / 68 px with
  Compact) instead of Docked's reserve (64 px); with no navigation bar below (Android
  side-strip layouts) the card also clears the system gesture area
  (`gestureFloor`, at least 24 px, less the view padding so the keyboard never
  changes the slot).
  - **Pages scroll under the card.** Floating, with or without Compact (phone dock, a player
    showing) add no reserve row (`bottomNavPlayerReserve` stays 0): the page
    area runs to the navigation bar and `_ScrollUnderInset` reports the slot as
    `MediaQuery` bottom padding (padding and viewPadding), which does not
    animate and follows `showPlayer`, not the sheet progress. A paint-only
    `_DockVeil` sits above the page and below the player sheet: a page-colour
    shadow halo around the card (`dockHaloShadow`, one knob `kDockHalo`: about
    80 % at the card edge, 0 about 20 px out). Where the page runs behind the
    bar (the phone's Docked bar) the gap under the card stays open
    and the page shows through it (#1404, `pageUnderBar`); where the page ends
    at the gap (tablet bottom bar, rail) a solid page-colour strip fills it.
    The halo hugs the real card, so it follows Compact, the
    tablet card and the rail card, and it is paint only above the slot; the
    veil absorbs taps in the slot only (the card's gaps), so rows in the halo
    stay tappable. Settings and Search draw the same halo around their page
    card (`DockFieldCard`), and a list ending above it pads its end by
    `kDockHaloReach`. The tablet Docked strip (64 px reserve) and desktop keep
    padding 0, byte-identical.
    With Hide on Scroll the veil takes the bar's tuck whether or not the dock
    is merged, so the halo sinks with the card instead of staying behind
    (#1388). The unmerged card (Docked bar + floating or Compact card) gives up
    only the bar: tucked, it, its halo and the notices rest above the system
    bottom inset (3-button bar or gesture handle).
  - **Docked = one flat block (SM2 P3).** On Settings and Search the Docked and
    Docked + Compact strip merges with the page field the same way (`mergedDock`
    no longer needs scroll-under; the seam also drops the strip's own top
    border). `DockFrame.docked` makes `DockFieldCard` one full-width flat
    `MiniDockCard(flat: true)`: the strip's fill (`dockedStripFill`, one tone on
    OLED), a hairline on top, no corners, halo or elevation, the field row
    padded 12 at the start, then a 16-inset divider while the strip is shown;
    the strip stays its own row below the field (the phone strip is the
    page's bottom padding, `DockFrame.bottom`; tablets keep the shell reserve). Nothing
    playing: the block alone on the nav bar. Keyboard: the strip folds (instant)
    and the block is the field bar on the keyboard.
  - **Tablets (S2c).** Bottom-nav tablets (600-839) and the touch rail (>= 840,
    compact-wide landscape excluded) get the same card and scroll-under. The
    card is the wide variant (`miniDockGeometry(paneWidth:)`): 72 px (56 px
    cover) Floating or 56 px Compact, centred at `min(pane - 2 * 24, 760)`, 16
    px above the navigation bar or pane bottom (slot 92 / 76). Its row gives
    the title the slack and hugs the controls to the end; Floating adds skip
    buttons and a Queue button, with a 48 px Play. The card height is fixed, so
    above 1.15x text scale the row is title-only (no artist line) and the slot
    never grows. On the rail the pane is one Column slot: an `Expanded` Stack of
    `_ScrollUnderInset(navigationShell)`, `_DockVeil` and the card (rail
    Docked keeps the flat strip below the pages). The veil absorbs taps in the
    gaps beside the card, so only the bottom-nav sheet surface (not the rail)
    expands on a drag there. Both hide with the 200 ms fade (none under Reduce
    Motion) while Now Playing is open. Pages reach tablet branches the phone
    path does not (album header row, two-column Home), so each scroll view on a
    width-gated branch uses `DockInsetBuilder` too; the probe runs at 390x844,
    834x1194 and 1194x834 (`dockProbeSizes`).
  - **Page rule.** Each page's main scroll view adds that bottom padding to its
    own trailing padding through `DockInsetBuilder`
    (`common_widgets/dock_inset.dart`: it hands the inset to the builder and
    removes the bottom padding below, so nested null-padding lists and
    `SafeArea`s never add it twice; 0 is a pass-through). Page `SafeArea`s
    around a scroll view use `bottom: false`. Non-scrolling pages (the
    Equalizer, whose action bar has its own `SafeArea`) and phone Settings (its
    search field is pinned below the list) keep the `SafeArea`, so their bottom
    bar sits above the card. A `SliverFillRemaining` empty state appends no
    trailing spacer; it pads its own child by the inset so it still centres
    above the card and the tab does not scroll. `EmptyState` / `ErrorState`
    carry a bottom `SafeArea`. A new scrolling page must follow the rule; the
    per-page probe is `test/helpers/dock_inset_probe.dart`.
  - **Sheets.** `showNavisModalSheet` on a branch navigator lifts its content
    by the same padding (it reads it in the sheet's own route context), so a
    sheet ends at the slot top under Floating/Compact and is untouched
    elsewhere. Given an `anchorContext` on a wide window (desktop runtime, or
    a touch device that is not a phone form factor, read from the anchor's
    context) it opens the same builder as a `showDesktopAnchoredPopover` of
    `popoverWidth` instead: the Now Playing Settings sheet is a 320 px popover
    on desktop and 480 px on touch tablets. The popover keeps 12 px plus the
    system padding (and the keyboard) on each side and closes itself when the
    window size changes, since its anchor rect is measured once at open.
    The song menus (`showSongContextMenu`, `showSearchSongMenu`, the playlist
    and downloads track menus) take an `anchorContext` from their touch
    callers (the row for a long-press, the ⋯ button for a tap): on a tablet
    they open the full sheet content as a 360 px popover, phones keep the
    sheet, and the desktop `anchor` Offset right-click menus are unchanged.
  The sheet's `collapsedInsets` / `collapsedRadius` / `collapsedBelow` paint
  the panel through a window shaped like the collapsed object (the whole sheet
  for Docked); one stable `ClipRRect` (never inserted or removed, so Now
  Playing is not remounted) lerps to full screen over the `edgeFade` travel and
  drops to `Clip.none` once open. All four edges ease, the bottom included, so
  the panel is already inside the object when it goes. For the merged object
  `collapsedCard` draws its surface over the panel in the same window, fading
  with the mini player (the panel itself stays opaque). Tap and swipe belong
  to the card only; a vertical drag from the gaps around it still expands.
  Progress (`miniPlayerProgress`, same row group, phone dock only; every
  other strip keeps the Edge) is `MiniProgressStyle`: Play Ring
  (default), Edge (the 3 px bar inside the card's clip), Fill, Cover
  or Off, all paint-only so the strip never changes size. A leaf
  `_MiniProgressPaint` watches `watchDisplayedPlaybackPosition`, so ticks
  repaint it, never the strip. Radio draws nothing but Edge's buffering bar.
- **Mini player motion.** `_SlideUpPlayerTransition` (bottom-sheet path only)
  arrives on the `showPlayer` false to true edge over `MotionPolicy.track`
  (240 ms; 120 ms reduced, the first token whose reduced value is a crossfade):
  the host fades and settles 16 px, then cover, title, Play and the end slot
  rise in turn through `_ArrivalRise` (30, 60, 90 and 120 ms offsets). The
  tree is the same under Reduce Motion (opacity only) so nothing remounts, and
  a host built with playback active starts at rest. Exit is a fade and 16 px
  drop. The heart and `RatingWidget` stars pulse with `likeBounce` (shared with
  `StarButton`) on a like or a tap; reduced motion skips it.
- **Soft ends.** The mini player is painted above the panel and the layout
  delegate puts it on the panel's top edge, so it rides the edge. Over the first
  15% of the travel (`ExpandablePlayerSheet.edgeFade`) `_miniOpacity` fades it
  out (a small `Opacity` on the mini player only), and when collapsing it fades
  back in on the edge as the panel lands, so nothing pops in one frame. It stops
  taking hits once faded.
- **No page layout, nav bar under the panel.** The shell extends the body
  behind the bottom navigation bar (`Scaffold.extendBody`) and keeps the page
  area clear of it with `_BottomNavInsetPadding`, so the page never resizes
  while the sheet moves. Open, Now Playing is on top of everything. The
  scaffold paints the bar above the body, so `_BottomNavReveal` eases it with
  the same 15%: the merged bar fades in place, the other bars also slide down
  out of sight and back (an `Opacity` and a `FractionalTranslation` on the bar's
  own layer, driven by the sheet progress). It is non-hit-testable
  (`IgnorePointer`), not focusable (`ExcludeFocus`) and out of semantics
  (`ExcludeSemantics`) whenever the sheet is above collapsed, so taps and screen
  readers reach the panel. The shell passes progress on with a 0.001 dedupe that
  always lets 0 and 1 through: dropping the last sub-0.001 step of a settle left
  the bar hidden after Back. The bar keeps its layout size.
  Expanded, Now Playing is fullscreen and keeps its own bottom system inset
  (it reads the raw view padding, since the shell scope removes it from
  `MediaQuery`). `test/src/routing/app_shell_navigation_b_desktop_player_mini_rails_test.dart` counts page
  layouts during an expand, a collapse and finger drags, and checks hit
  testing and semantics of the bar, and that Back, predictive back, swipe,
  fling, a programmatic collapse, reduced motion and a quick re-open all end
  with the bar shown.
- **Callbacks.** `onExpand` and `onCollapse` report a user gesture at drag
  release, while the settle runs (the settle is not restarted when the parent
  mirrors the state back in). `onDragStart` lets the shell
  dismiss the keyboard before the sheet moves. Reduced motion jumps straight to
  the target.
- **Queue swipe.** A fast upward swipe on the fully expanded sheet calls
  `onSwipeUp`, except when it started in the bottom guard zone (120 dp plus the
  system inset read from the view, which the shell scope removes from
  `MediaQuery`, plus the system gesture inset).

### Now Playing layouts

`AppSettings.nowPlayingLayout` (`now_playing_layout`; Appearance › Layout ›
Now Playing Layout) selects the full player's arrangement. `_NpLayout.parse`
in `now_playing_screen.dart` maps `coverFirst` to Modern (named Cover First
before 2.0; the stored id is unchanged), `upNext` to Up Next,
`classic` to Classic and every other value (garbage) to Modern, the default.
The retired Just the Music (`justTheMusic`, removed in 2.0) is not in
`AppSettingsModel.nowPlayingLayouts`, so `SettingsRepository` reads a stored
one as Modern (the stored row is untouched until the user picks a layout); a
Look saved with it applies Modern (`AppearanceSnapshot.fromJson`). The desktop stage renders
the stored layout as its three forms (see the desktop stage section); the desktop Mini Player
window, legacy desktop paths and the compact-wide landscape strip stay Classic.
The settings row is visible on every platform; on desktop its Classic, Modern
and Up Next tiles use desktop subtitles
(`appearanceNowPlayingLayout*SubDesktop`). The picker is a radio list (title plus the layout's
own sub per tile), not segments: three names clip on phones. Looks capture the
setting (NPL1; starters do not carry it).

`AppSettings.nowPlayingTitleAlign` (`now_playing_title_align`; Appearance › Layout,
Title Alignment, a Centred / Aligned segmented control right under the layout list)
aligns the title block on the phone body in all three layouts: Aligned puts each
line at the edge of its own script (`NowPlayingTitleBlock.scriptAligned`: the
title, the artist line and the album line, or the folded "Artist · Album" line,
each by `firstStrongDirection` of its text, so an Arabic artist sits right under
an English title, whatever the app locale; the tap target hugs the glyphs). The
phone `buildTrackInfo` calls in `now_playing_screen.dart` pass `startAligned` and wrap
the block in a full-width `SizedBox` (the switcher's `Stack` would otherwise centre
a shrink-wrapped block). Tablet,
the desktop stage (which already starts its lyrics-mode title at the cover edge),
compact-wide and the Mini Player ignore it. Centred is the default.

Modern (phone, and touch tablets from 760 dp) draws the cover edge to edge
under the status bar, ignoring the artwork shape (`NowPlayingCover.ignoreArtShape`).
The top bar floats over the art with a white handle on a top scrim. The pure
`nowPlayingCoverFirstGeometry` picks the side form (`w >= 1.25 h` and half the
width minus 64 >= 400: cover on the left half full height, controls column of
at most 480 on the right) or the stack form (column `min(w - 64, 560)`).
`nowPlayingCoverFirstBand` sizes the stack band as
`clamp(h - pad - controls + overlap, overlap + 120, w * cap)`: controls are
laid out first and the band takes what is left, fading into the backdrop over
the overlap (56 dp phone, 80 dp tablet). The geometry is computed once from the
body size and shared by the top bar and the body. Cast sits in the action row
(five buttons on slots 0, 2, 3, 4, 6 of the slot grid; cast shows the glowing icon while casting, no name under it); radio has no action row, so cast stays in the top bar. On the
phone the band is capped by the page height (not its width) so the art fills
down to the title, cropped at the sides. Two opt-in settings (#1380, stack form
only; the tablet side form keeps its half-width bleed) change only the band's
content, never `_CoverFirstStackDelegate`, so the title, seek bar, transport and
actions keep today's rects. **Show Full Cover** (`nowPlayingFullCover`) swaps the
bleed art for a centred square card on the usual backdrop (`_FullCoverCard`:
`buildCurrentArt` with `ignoreArtShape`, 14 dp corners, no fade and no top
scrim). `nowPlayingFullCoverSide` picks the side, `min(band width - 32, space
above the title - top reserve - 48, 520)` (24 dp clear above and below), where the reserve is the status bar
inset plus 28 dp (56 for radio and the tablet, whose top bar holds cast and
chevron); the card is centred in that room, below 150 dp it returns null and the
banner is drawn. **Card Effect** (`nowPlayingCardEffect`): Shadow is black 35 %,
blur 24, y 8; Glow is a no-offset halo in the cover's average colour from the
colour field (`backgroundCoverColourFieldProvider`), alpha
`nowPlayingGlowAlpha(luminance)` falling from 0.55 to 0.15 as the cover
lightens, blur `nowPlayingGlowBlur` capped at 32 and at the air under the card
so it cannot reach the title; until the cover is sampled Glow draws the Shadow.
**Push Status Bar Down** (`nowPlayingPushStatusBar`, banner and card): the band
widget keeps its rect and puts `MediaQuery.paddingOf(context).top` of strip
(`nowPlayingStatusStrip`) above its content (`nowPlayingCoverFirstContent`);
the strip is `CoverColourField.topRowAverage` darkened 60 % toward black
(`nowPlayingStatusStripColour`), the theme surface until sampled; lyrics in the
band then clear 18 dp from the content top instead of inset + 18. The three
keys are also readable and writable through the diagnostics settings endpoint.
Modern has no info chip (the cover stays unobstructed;
its info lives in Track Info, opened by holding the title); only the cast
next-track hint keeps the info slot while casting rendered audio, and
`NowPlayingPhoneLayout.compute(showInfoChip: false)` gives the freed height to
the gaps.

**Phone action row (NP-o1).** On the portrait phone the layouts share one
row of five equal slots over the full body width, in order Cast, Queue, Like,
Lyrics, Settings (owner 2026-12-11; `NowPlayingActionRow.phoneGrid`). With casting
off the row collapses to four buttons spread evenly over the same span, Queue
first, never an empty slot; Classic, Modern and Up Next radio have no row. The
grid is centred on the body's axis, so with Cast present Like sits under Play (the collapsed four-button row has no centre slot), and its outer slots sit under the transport's
outer buttons: the transport row measures the distance after layout
(`NowPlayingTransport.outerHalfSpan`, published like `quickActionsShown`) and
the row reads it (until it reports, the outer slots sit 48 dp from the edges).
The step is 56-73 dp. Cast moves out
of the phone top bar for songs (it stays there for radio). The row ends on the
safe area; in Up Next it ends 14 dp above the peek, which
becomes header-only (and drops the info line) when the body is under 700 dp or
no row fits above the cover floor.

Up Next (`upNext`, `now_playing_up_next.dart`) is retired on
phones (QU1): `_NpLayout.parse` renders a stored `upNext` as Modern on a
phone form factor and on a touch tablet whose body is narrower than 760 dp
(`nowPlayingUpNextRetired`, one rule for the screen, the Appearance picker and
its preview stage, which list three layouts there); a one-time step in
`cache_system_upgrade_service.dart` rewrites a stored `upNext` to `coverFirst`
on a phone (a tablet or desktop install keeps it). Tablets wide enough (760 dp
and up) and desktop keep the layout: Classic plus a list of the next songs
under the controls, an "Up Next" header with a Queue button, then
`QueueTrackTile` rows (title, artist, duration; tapping one calls `playFromIndex`,
which for a casting session changes only the local logical index, the cast
target does not change). `nowPlayingUpNextIndexes` windows the rows from
`queuePlayingIndex` (not the null-while-disabled current index) in play order,
wrapping on repeat all or group, and the panel keeps its height with "Nothing
Up Next" at the end of the queue.

On the portrait phone body the queue is one surface with three stops, Hidden,
Peek and Full: `NowPlayingQueueSheet` (`now_playing_queue_sheet.dart`). One
controller holds its position (0 Hidden, `peekValue` Peek, 1 Full) and the same
surface (pill, Up Next header, rows) is drawn at every stop, so nothing
crossfades or pops in while it travels; its rows mount at the first drag frame
and turn interactive and announced only once it settles at Full (`_rowsLive`).
Hidden rests below the body inside an `Offstage` (nothing paints, hits,
announces or ticks) and is where Now Playing opens, also after leaving at Peek
or Full. The Peek is Now Playing's own state (never a route), remembered while
the sheet is mounted: a header of the queue title (one line, ellipsised), the
cast status line when casting (`CastTitleWithStatus`, capped at 1.3x text scale;
`nowPlayingQueueHeaderHeight` clamps the same way so the reserve is exact) and
3, 2 or 1 compact rows (`nowPlayingPeekStopFit`; header-only when even one row
would push the cover or band under its floor, as at 320x568 text 2.0). The Peek
re-flows the body instead of covering it (`peekReserve`, capped by
`nowPlayingPeekReserveCap`), so the cover, title, seek bar and transport stay
visible. Tapping the Peek header opens Full, the chevron there goes back to
Hidden, and Back at Peek returns to Hidden (`collapsePeek`). Full is the shell's
`PlayerOverlayRoute.queue`, so Back, Escape, the Queue button, the mini player,
the notification and the diagnostics API all flip the route and the sheet follows
without a second animation or haptic.

Full mounts the F2 queue list (`QueueUpNextList`): a History fold on top
(closed by default), the playing song pinned in its own row, the upcoming rows
(reorderable by the grip, swipe to remove) and the repeat-all tail in one scroll
view, under an "Up Next · n of N" header; the bottom bar is three equal buttons
(Clear in the error colour). `QueueSheetDragTracker` owns the pull-down from the
top edge. A pointer that lands on a live grip never drags the sheet. Every
live touch grip carries `queueGripMarker` (the F2 list, the tablet rows and
unknown-track rows), checked by `queueListAtTopAt`, and by the tracker at
pointer down, since a flick scrolls the grip away from that point. The tracker
releases its reorder lock when the last pointer goes up or is cancelled,
because a cancelled drag never calls `onReorderEnd`.

Gestures: a drag settles by position or velocity (`_settle`). A slow release
under halfway from Peek to Full settles at the Peek, a slow pull down from Peek
that took more than half of it away closes to Hidden, and past halfway it goes
to Full. A moderate upward fling from Hidden (300-1200 px/s,
`strongFlingVelocityThreshold`) released at or just under the Peek stops there; a
strong one, or one released past it, goes to Full in one motion. A fling down is
Hidden. The haptic lock at Peek: one light `NavisHaptics.tick` per gesture, at
most, when a finger enters the band `_settle` snaps to the Peek (none on a flick,
none leaving it), or on arrival of a release that settles there unless it already
ticked; animations play none. Opening or closing the route plays one haptic
(`NavService.showQueue` / `_hideQueueWithAnimation`), an external flip (Back, tab
change) none. A host without a finger on the sheet relays a drag through
`dragStart`, `dragUpdate`, `dragEnd` and `dragCancel`. The next ten upcoming
thumbnails are precached through `CoverArtLoadCoordinator`.
At full the sheet owns the screen's top edge (QU1 P2). A portrait phone body
that hosts it runs full-bleed (a hit test stops at its parent's bounds, so a
sheet bled up by paint alone would lose touches in the bled band): the
screen's `Stack` puts the body in `Positioned.fill` with the top bar floating
over it, and `_NowPlayingBody.topBarExtent` (status bar + bar) shifts Classic
and Up Next's column down by that much, with `MediaQuery`'s top
padding removed there. The column keeps the constraints the `SafeArea` and bar
gave it (the fit helpers and every rest golden see its height); Modern
already drew under the bar. The sheet's `bodyHeight` is the full-bleed height
(`_range` and `halfTop` grow by the extent). Inside the surface the top padding
is `clamp(safeTop - sheetTopY, 0, safeTop)`, and an `AnnotatedRegion` sets the
status-bar icon brightness from the surface colour. `topBarFade` (a notifier
the screen owns, like `halfFade`) rises 0 → 1 as the sheet covers the bar; the
bar fades and, from the first overlap, leaves hit testing, semantics and focus.
`withQueueSheet(body, claimRegions:, claimExclusions:)` in `now_playing_screen.dart`
is the one way a phone body hosts it. A pull raises the sheet only from the
body's controls. Classic and Modern share one default claim (the title
block, transport and action row keys, so the box runs from the title to the
icon row: #1321). The seek bar is excluded (`claimExclusions`: a vertical drag taking the
gesture off a pressed slider would seek on its cancel), as are the cover and
band, where a slow up-drag does nothing and a fling still opens the queue (the
title block sits inside every layout's controls region and pulls). The
system-edge strip and the 120 dp queue guard above it both use the larger of
the view padding and the system gesture inset, never their sum. While the sheet
is hidden the track title node offers a "Show Up Next" semantics action
(`NowPlayingTitleBlock.onShowUpNext` -> `NowPlayingQueueSheetState.showPeek`;
absent mid-drag, on tablets, radio and Up Next); what the peek covers leaves
semantics and focus.
The sheet reports `onHostsQueueChanged` (post-frame) so `AppShell` sets
`npOwnsQueue = hosts && expanded`: `_QueueOverlay` is not mounted then, the
phone player drag is off while the queue is open, and `showQueueOnly` with Now
Playing collapsed keeps the overlay. Radio, Classic and Modern keep the
overlay; rotating to landscape closes the queue as before. While inline lyrics show
on a phone layout (LY1), they fill a band from the drag handle (+18 dp) to
`_lyricsBandGap` (12 dp) above the title block, 24 dp side margins, with the
cover hidden under it and no control moving; the band fades its top and bottom
`lyricsFadeShare` (17%, one alpha mask shared by every lyrics surface). Tablet and
desktop inline lyrics keep their square slot (`buildArtOrLyrics`, `wideLyrics`
for Up Next) with the same 17% mask. Touch tablet: as many rows as the height allows, never fewer than 2, with
no cap (`NowPlayingUpNextFit` with `minRows: 2`, no `maxRows`; the desktop stage's
lists keep their 6 and 10). Side form: `n = max(2, floor((room - controls - 20 -
header) / rowH))` in the controls column, which leaves 20 + two rows for the list
and scales down only when it must (4 rows at 1280x800, 3 with 24/48 system bar
insets, 7 at 1366x1024; rows are 72 dp at the default density, so 2 at the Duo's
951x669 and 2 at text scale 2.0). Stack form
(`NowPlayingUpNextStackDelegate`): the cover keeps priority up to its cap, the
list takes the rest, at least `minPeek` (two rows); when the cover plus two rows
does not fit (800x1280, 834x1194) the cover gives up the difference down to
`artFloorMin`, and a body too short even for `minPeek` lets it win. The tablet
list keeps only two rows of height when the queue is shorter than its rows (no
empty panel below the last song). Radio, desktop runtime, compact-wide and compact
embedded stay Classic with no peek, and inline lyrics keep it. The peek is
wrapped in a `Listener` (no gesture arena, so swipe-down collapse is
untouched) that calls `onOpenQueue` on an upward fling over 300 px/s: on the
phone the rows sit in the sheet's bottom guard zone
(`_bottomQueueSwipeGuardHeight`), where the sheet's own swipe-up does not
start, so the Listener is the only swipe owner there; on tablets it is
disabled when the host `GestureDetector` owns the swipe (wide embedded), so
exactly one handler fires.

The sheet's Sound section is replaced by `_NowPlayingQuickToggles`
(`now_playing_quick_toggles.dart`) where the transport has no EQ, Mix, Repeat
or Speed buttons (the desktop stage's Immersive lyrics strip): Equalizer,
Instant Mix, Repeat and Speed tiles. Equalizer and Speed read
`castFeatureUnavailableProvider` and stay in place, disabled, with "Not
available while casting"; the tiles hide on radio. Holding the Modern title
opens Track Info (`showMediaInfo`, anchored to the line or body that opened it). The desktop Mini Player window and compact-wide strip
stay Classic.

### Now Playing phone layout

Portrait phones (compact width, not wide-embedded) size the Now Playing body
with `NowPlayingPhoneLayout.compute` (`now_playing_phone_layout.dart`), a pure
function of the body width and height (inside the handle, status bar and
bottom inset), the text scaler, and whether the source is radio or external.
`_PhoneNowPlayingColumn` (`now_playing_phone_body.dart`) renders its result.
Classic (touch, 760 px and up), split, standard, desktop and compact-wide
layouts keep their own geometry. With cast available the phone top bar is
56 dp and the cast button is in it, not in the action row.

- **Class by body height.** Short < 620 dp, normal 620-829, tall >= 830. Short
  uses 20/15 sp title/artist with the album folded into one "Artist · Album"
  line (each part still tappable, each ellipsized). Normal is the long-standing
  20/15/13 sp. Tall steps up to 24/17/14 sp and, from 380 dp wide, a 62 dp Play
  button (`_TransportControls.large`) with 34 dp icon and 32 dp skip icons.
- **Priority order.** Controls get their real height first and are pinned to
  the bottom: title block, info pager (line and dots), seek bar, transport,
  action row (songs end on it: the body's bottom padding is the safe area, so
  the bottom gap is 0; radio keeps 8-16), bottom gap. Block heights are modelled from the Material 3 line
  heights (`ceil`ed like the rendered text) and pinned to the rendered widgets
  by `now_playing_phone_layout_widget_test.dart`. The artwork is the flexible
  element: it shrinks on short screens and grows up to the width minus its
  margin (24 dp, easing to 16 dp between 780 and 860 dp of body height).
- **Gaps (min to max dp).** Handle to art 4-16, art to title 12-28, title to
  info 8-16, info to seek 8-20, seek to transport 8-24, transport to actions
  8-16, bottom 0 (radio 8-16). One shared factor `t` interpolates every gap.
- **Sizing order.** (1) Artwork up to its maximum with minimum gaps; (2) raise
  `t` until the gaps reach their maximum; (3) the remaining slack goes 60%
  above the artwork (lowering the composition toward the thumb) and 40% between
  artwork and title. Radio, which has no info line, seek bar or action row,
  shares the slack 40/30/30 above the artwork, between artwork and title, and
  between title and transport. Modern (Cover First) radio (#1320) instead
  keeps a fixed 20 dp title to transport gap (`modernRadioAfterTitleRange`)
  (the Cover First stack sizes the cover band from the controls, so no slack
  sits between title and transport); its title block
  (`radioFlow`) may wrap the station title to two lines and drops an artist
  line that repeats the title (no ICY metadata), so the title block takes its
  natural height and the cover band follows the controls.
- **Scrub overlay (#1323).** `NowPlayingSeekBar` publishes the drag as a
  `ValueNotifier<NowPlayingScrub?>` (`target`; the screen
  owns it, like `quickActionsShown`). `NowPlayingScrubVeil`
  (`now_playing_scrub_veil.dart`) listens on it over the art in every layout
  (`buildCurrentArt`, and the Cover First band with a bottom inset for the
  controls overlap): a dark veil and the target time at 112 sp (`h:mm:ss` from an hour;
  `FittedBox` scales it down to the art; no delta pill), clipped to the art
  shape, faded with `MotionPolicy.surface`
  (instant under reduced motion) and hidden from semantics. The slider's
  track and thumb grow while dragging, and reaching 0:00 or the end plays one
  `slidersAndRulers` tick per arrival. Radio and the 48 dp thumbnail have no
  veil, and it does not show while inline lyrics replace the art (no art to
  dim).
- **Small screens.** The artwork may shrink below its preferred 62% of the
  width (capped at 320 dp) down to 45% (120-200 dp). On short phones only, the
  info pager is dropped when the artwork would otherwise fall below the
  preferred size. If even the floor does not fit (very large text,
  `scalesUpper`) the artwork and title are scaled down together
  (`FittedBox`) to the room above the controls. Nothing in the phone body
  scrolls: a scroll view there took the swipe-down-to-dismiss drag (reported
  with Arabic titles) and there is no height at which the controls flatten
  into one scroll view. (The inline lyrics list scrolls inside its own band,
  or cover square on tablet and desktop, by design.)
- **Script-independent text.** The title, artist and album lines render with a
  forced strut at the modelled line height (`titleStrut`, `artistStrut`,
  `albumStrut`, built from the style so the Latin pixels are unchanged), so an
  Arabic or CJK fallback font cannot make the title block taller than the
  budget. Radio artist links share one bounded, ellipsized row on portrait
  phones, so every visible link remains tappable and the Live label stays
  inside the title block. The title block is also clipped to its modelled
  height. Anything the model leaves over collects above the cover, and a few
  dp of misjudged height are clipped,
  never an overflow.
- **Exact squares.** The cover, its placeholder and radio art render in a
  `SizedBox.square` of the computed size; so does the tablet and desktop inline
  lyrics slot (the phone lyrics fill the band above the title instead).

Why: Gramophone, Auxio, Namida, Retro, Metrolist and Symfonium all give the
controls their real size at the bottom and let the cover absorb height ("the
cover has last priority for space"), growing to the width minus a 16-24 dp
margin; only slack beyond that becomes space around the cover. Gaps follow a
4/8/12/16/20/24 rhythm with a minimum and maximum instead of fixed values, and
titles sit at 20-24 sp with the artist at 15-19 sp. The previous layout stopped
the cover at the width, centred the leftover height as two equal holes, and
switched to a top-aligned scroll below 700 dp that clipped the action row and,
with three-button navigation, the Play button.

### Lyrics Display

The `LyricsDisplayWidget` supports both synced and unsynced lyrics:

```dart
LyricsDisplayWidget(
  lyrics: lyricsList,
  currentPosition: playbackPosition,
  onSeek: (position) => audioHandler.seek(position),
)
```

Features:
- Auto-scroll to current line
- Synced lines share one size and weight (`titleMedium`, w600) so the active
  line never reflows; only the ink moves: past lines `onSurface` at 0.5 alpha,
  upcoming 0.62, the active line `primary`, animated over
  `MotionPolicy.lyricLine` (220 ms). The scroll takes 300 ms on the standard
  curve. Reduce Motion: ink and scroll jump instantly.
- Tap to seek (synced lyrics)
- Stage style (N5c): `PlaybackLyricsContent(stageStyle: LyricsStageStyle)`
  is the desktop stage's lyrics mode look, null everywhere else. Synced lines
  are start-aligned in `onSurface`, the current one w700 at the style's bigger
  size (the list reflows, accepted here), the others w600 and falling off in
  alpha over five lines (Cover Stays 0.5 to 0.14 before and 0.36 to 0.10 after
  the current line; Immersive flat 0.5 / 0.36). The reading column is the
  style's `maxWidth` (no 6% padding), the current line rests at its
  `followAlignment`, a fade of `lyricsFadeShare` (17%, capped at 96 px, `lyricsStageFadeMaxPx`) masks the
  pane's top and bottom edges and the
  source and attribution labels start-align with the lines. Unsynced text is
  plain start-aligned text. Instrumental, none, error and loading are the same
  views.
- Touch dragging, mouse-wheel and trackpad browsing suspend following; the
  existing 2.5-second grace period starts after the final interaction. A
  re-center button resumes immediately. Obsolete follow animations are
  cancelled without changing audio position; only a lyric tap calls `onSeek`.
- Graceful fallback for unsynced/missing lyrics; unsynced text comes from
  `plainLyricsText` (`value`, else the server's structured lines without a
  start time), the same helper the lyrics cache write uses

While `lrclib.lyrics` is allowed, `LyricsResolver` first returns cached synced
lyrics from either source. It then asks the server: server synced lyrics win
immediately; server plain or empty lyrics allow an LRCLIB synced upgrade.
Without a synced result, server plain wins over LRCLIB plain, followed by
stale cached lyrics. LRCLIB cooldown skips the external request, preserving
server and cached lyrics. Now Playing also skips an LRCLIB synced upgrade
when the server returns plain lyrics and the cache records a failed upgrade
within seven days, including when `cacheServerLyrics` is false. This retains
the failure marker and stored plain lyrics; server synced lyrics still win
immediately. With LRCLIB disabled the existing cached-server →
server → stale-cache path applies. Offline lookups retain the synced-cache
shortcut and allowed LRCLIB lookup before falling back to stale cached lyrics.
The switch lives in Settings › Integrations › LRCLIB. An LRCLIB result passes
on its `normalizeMetadata` title, artist, album and duration score; among
passing results one with the same edition qualifiers ("(Japanese Version)") wins over another version,
whose lyrics may be in another language. Schema 92 deletes only legacy
LRCLIB cache rows (camelCase and snake_case sources) once during upgrade;
server lyrics and all newly fetched edition-aware lyrics survive reopen.
The schema version is the durable completion marker, so no settings column
or repeated TTL-based purge is needed. Downloaded audio files are unaffected.
Downloaded songs whose LRCLIB cache entries were purged are eligible for the
existing `DownloadService` lyrics backfill on startup (and, on Android, in a
time-boxed share of the background sync worker, which never starts the download
queue; see the background sync recovery plan); it follows the
downloads network policy — any connection unless the user restricted
downloads to Wi-Fi — and refetches through the lyrics resolver when LRCLIB
lookups are enabled. A pass blocked at startup (no server connection yet,
network not allowed) re-arms from the queue pump that already reacts to
connectivity and policy changes. An LRCLIB 429/503 pauses only lyrics: artwork
continues, progress includes `resumeAt`, and a service-owned timer re-arms the
lyrics gate automatically after cooldown. The timer is cancelled on teardown,
LRCLIB/lyrics integration disablement, or a network-policy block; connectivity
and policy changes re-arm pending work. Completed songs are skipped only
across a rate-limit resume; any other interruption clears the pass-local
visited set on the next pass. A manual run retains its forced-upgrade intent
across cooldowns. Backfill pauses while a song's stream load holds new work
and never runs twice at once. App launch, each foreground return, library-sync
completion (automatic, manual or pull-to-refresh), reconnect and existing
policy/client changes and reconciliation completion re-arm the same gates.
Lyrics progress counts only the songs a pass will request (no cached synced
lyrics, no recent miss). Plain-only lyrics that cannot be upgraded (LRCLIB off,
or no artist/title) get the same one-week checked marker, which re-enabling
LRCLIB clears so the upgrade is retried.
A local joined metadata query shares the pass's synced-upgrade predicate,
including the seven-day miss/failure backoff, so only currently actionable
lyrics gaps reopen the gate. Artwork presence is verified once per cover in
memory; store writes, missing-file detection during a pass and pruning
invalidate that cover. A cover file deleted outside the store is not noticed by
repeat triggers until the next app start.
Download removal uses the same pruning hook. Repeat triggers with complete
metadata or only recent lyrics misses skip automatic passes and repeated disk
checks. Triggers during a running pass coalesce; triggers during a pending
LRCLIB cooldown preserve its deadline and resume timer. Each item rechecks stop
state and network eligibility after the playback hold and before its network
work; teardown releases held passes without starting requests, and a mid-pass network
restriction leaves the pass pending for the existing pump. Promoting a
rolling-cached track to a permanent download prefetches lyrics alongside its
cover art. A server connection appearing also re-arms a blocked pass. When every
attempted source answers successfully without lyrics for a downloaded song,
the backfill records the miss (`failureCount`, `lastFailedAt`) and skips that
song for a week, including server-only misses while LRCLIB is disabled. When
its effective permission (Online services, LRCLIB and lyrics switches) changes
from off to on, the existing single-flight backfill pump clears that backoff in
one DAO update for rows with neither synced nor plain lyrics and no instrumental
marker, then reopens the automatic lyrics gate. The reset waits for an active
pass and persists even while offline. The first observed permission at startup
and repeated enabled values do not reset backoff; rows with real lyrics and
instrumental rows are untouched. Missing lyrics counts still include server-only
misses while LRCLIB is off. A successful LRCLIB attempt that returns only plain
lyrics or no synced upgrade records the same seven-day backoff while retaining
the selected plain lyrics. Failure metadata never hides stored lyrics. Rate limits
and transport/API failures do not count as failed synced upgrades. Cache upserts
atomically reject plain writes over a non-empty synced row, including concurrent
on-demand and backfill lookups. On-demand server lookups for permanent downloads
use the same durable lyrics cache: plain results retain recent upgrade-failure
metadata, while synced results clear it. Server lyrics for other songs remain
uncached.
Lyrics rows of permanent downloads survive a library rebuild: the
provisional-metadata cleanup spares them while their songs are being
re-confirmed, like download covers. Lyrics may therefore be unavailable
offline only until a backfill pass or an allowed on-demand lookup fetches
them.

`DownloadService.runBackfillNow()` waits for an automatic pass, then forces a
fresh lyrics pass followed by an artwork pass; concurrent manual calls share
one future. Force bypasses the seven-day miss/upgrade backoff, while preserving
stop state, connectivity, Wi-Fi-only rules, playback holds and LRCLIB cooldown.
Pressing Backfill now during cooldown arms the pending lyrics run; Downloads
shows “Lyrics paused, resuming in m:ss” with a live countdown. The pause remains
visible throughout a cooldown, including pass-start progress. The widget owns
its countdown timer through a progress subscription initialized in `initState`,
and cancels it when cooldown progress ends or the widget is disposed. LRCLIB
shares one `RequestLimiter` across exact and search requests: at most two starts per
second, one background start per second and two in flight. Download prefetch
and backfill use the background budget; Now Playing takes priority in the
foreground queue. Teardown and policy blocks cancel queued and in-flight
LRCLIB background requests through the limiter and Dio cancellation token.
Cooldowns honor Retry-After up to ten minutes; without a
valid header, consecutive cooldown episodes double from 60 seconds to the
same cap. Non-future Retry-After values use a one-second cooldown so the
interrupted lookup remains eligible for resumption. A successful response
(including a definitive 404) resets backoff;
a response started before a newer cooldown cannot reset that episode.
Automatic passes use those same gates and run sequentially so progress has one
active phase. The seeded broadcast `backfillProgress` stream and
`currentBackfillProgress` expose `BackfillProgress`: `phase` (`idle`, `lyrics`,
`artwork`), checked-item `done`/`total`, `blockedReason` (`none`, `offline`,
`wifiOnly`, `rateLimited`), the lyrics cooldown `resumeAt`, and `lastResult`
counts (`lyricsResolved`, `artworkStored`) for the current/latest run. Already-present or backed-off items
advance progress without incrementing result counts. Internal failures log
silently; only a blocked reason is intended for UI display.

Artwork backfill first uses `PermanentArtworkStore.ensureWithResult` to
distinguish a stored/existing cover from server absence or a retryable failure.
HTTP 404/410, Subsonic error 70 JSON/XML documents, and the probed Navidrome
placeholder allow fallback; empty bodies, authentication/forbidden/proxy errors
(including Cloudflare 403), 5xx, transport errors and other non-image payloads
remain retryable failures. The 2026-10-17 token-authenticated, read-only probe
used the exact app `AppConstants.userAgent` (the earlier curl-signature 403
was Cloudflare error 1010, not a server response):

| Case | HTTP | Content-Type | Bytes | SHA-256 |
|---|---|---|---|---|
| Album without `coverArt` in list and detail | 200 | `image/webp` | 69228 | `273a4dbd61dfbb0a12d5d8ffe780eb7a3d4d000bc9771c5411cc70ae4dfa8a1f` |
| Nonexistent cover ID (Subsonic error 70) | 200 | `application/json` | 185 | `376b9f8540e5d65f1bc622c88ffbdcb3317f0a90e58381af460759ef1ae87041` |

The cover-less album returned Navidrome's stock blue-record image with the
same hash on repeat. Only that exact placeholder hash is recognised; this is
a server-specific ceiling, not general placeholder detection. When the server
has no cover, backfill searches tracks through the shared guarded `DeezerApiClient`, checks
`pickBestTrackMatch`'s existing score/ambiguity rules, and additionally requires
an album-field score of at least `kLocalTrackMatcherMinimumFieldScore` (0.75).
The existing `deezerArtistImages` feature gate and
`integrationAllowsArtworkUri` must allow the request. This intentionally keeps
the existing gate for every dzcdn image rather than adding an album-only
switch; bytes load through a guarded Deezer Dio and count as `coverArt` network
usage. Provider disposal closes that transport synchronously before waiting for
service teardown, so a stuck pass cannot retain it. `storeBytes` shares the
store's signature validation, the existing `kMaxArtworkResponseBytes` limit
(20 MiB), part-file/rename and index path with server covers. Fallback files use the server cover ID, so
all display paths find them and pruning retains them. Empty cover IDs remain
missing; there is no synthetic display key or cover provenance. A Deezer cover
therefore persists even if server art is added later.

Neither iOS nor macOS is released yet; iOS status is in the [iOS testing playbook](platforms/ios-testing-playbook.md).
Their native configuration floors are iOS 16 and macOS 12; Linux validation does
not certify either runner. macOS status and open work are in the
[2.0 milestone](https://github.com/Porthorion/Navis/milestone/1).

## UI libraries and localization

Navis uses the standalone `material_ui` and `cupertino_ui` design libraries.
The `cupertino_icons` dependency supplies the icon font referenced by Cupertino
and platform-adaptive library widgets, including release builds.
Application widgets, themes and test harnesses use their types consistently;
`go_router` 18 therefore recognizes the modern `MaterialApp` and preserves its
Material page behavior. Core widgets, services and gestures remain in Flutter.
The handwritten `lib/l10n/navis_localizations.dart` combines Navis strings with
modern design-library delegates. Generated localization output is left intact;
its legacy delegate list is not used by application harnesses. Application
strings currently support English; design-library localization also supports
RTL languages without claiming Navis translations for those languages.

The release-notes Markdown subtree alone uses `MaterialUiCompatibilityBridge`
with a legacy theme below it, because `flutter_markdown_plus` still requires
framework Material types. Remove this scoped, deprecated compatibility utility
when that dependency migrates. The desktop input boundary, presentation host,
startup session hold, theme seeds, OLED colors and router lifetime remain owned by
Navis.

## Routing Structure

Routes are declared in `lib/src/routing/app_router.dart` from the path
segments in `lib/src/routing/app_routes.dart`. `AppRoutes` is the only place
route locations are written: it builds every location, URL-encodes entity ids
into single path segments, and defines `ShellBranch` (the four tab branches in
router order) and `SettingsPage`. A source guard in
`test/src/routing/app_router_test.dart` fails on route string literals outside
`app_routes.dart` and on direct router calls outside `lib/src/routing/` except
a short, justified allowlist (sign-in/out, onboarding, full-screen rebuilds and
the diagnostics API). Another test resolves every `AppRoutes` location against
the real router.

### Main Routes

Full-screen flows, outside the tab shell:

- `/login` - Login screen (unauthenticated)
- `/initial-sync` - recoverable full-screen first-catalog route; it takes priority over versioned onboarding and opens Home only after complete catalog evidence
- `/library-rebuild?reason=…` - mandatory and user-started recoverable library rebuilds
- `/onboarding` - full-screen, versioned first-run customization before normal authenticated routing; `?review=1` re-runs it from Settings. Windows 600 wide and up (and 700 tall) show the steps in a framed panel (at most 560 wide) over `OnboardingBackdrop` (`common_widgets/onboarding_backdrop.dart`, also behind `/login` and the first sync); phones and short windows keep the full page with a left-aligned header

Tab shell (`StatefulShellRoute.indexedStack`, branches Home, Library, Search,
Settings):

- `/` - Home
- `/library?section=<albums|liked|artists|genres|playlists|radio>` - Library; the section is part of the location
- `/library/artists/:id` and `/library/artists/:id/top-tracks` - Artist detail
  and its top-tracks playlist; `?name=` names an artist the library may not hold
  yet
- `/library/albums/:id` - Album detail; `?name=` and `&artist=` name an album
  the library may not hold yet
- `/library/playlists/:id` - Playlist detail
- `/library/listenbrainz/:sourcePatch` - ListenBrainz weekly playlist
- `/library/liked-albums`, `/library/liked-artists` - Full liked lists
- `/search` - Search
- `/settings` - Settings
- `/settings/server` (Server Information: a status hero card with the host, the
  stored ping fingerprint as "Navidrome 0.55.0" (host only unless both type and
  version are stored),
  "Connected via <address in use>" and Test Connection; each address row shows a
  check, "!" or spinner glyph for the existing check, an "In Use" tag, a failure
  line, and an edit pencil on the second address only, or an "Add a Home or
  Outside Address" row (address labels are Title Case); Sign Out is an outlined button at the end of Account), `/settings/integrations` (with one
  detail page per service: `/deezer`, `/last-fm`, `/listenbrainz`, `/lrclib`,
  `/radio`, `/linked-artwork`, `/updates`, `/autoeq`; the credential state and
  the service's feature switches live on the detail page, and the server
  Scrobbling switch sits on the list, written only through
  `SettingsRepository.setScrobbleEnabled`), `/settings/cache`, `/settings/downloads`, `/settings/sync`,
  `/settings/playback`, `/settings/equalizer`, `/settings/appearance` (with `/colors`, `/layout`, `/shape`), `/settings/interface`,
  `/settings/about`, `/settings/unavailable-items`
- `/settings/downloads` is the Download Settings page (`DownloadSettingsScreen`): a usage row with an Open button, Quality (value rows that open the radio-list sheet), Automatic (Auto-Download Liked, Wi-Fi only), an Advanced group (concurrent downloads, custom folder, files-app note, manual matching, missing artwork and lyrics backfill) and Remove All Downloads in its own error-tinted box (the confirm runs first; cancelling deletes nothing). The folder hold banner shows here and on the manager. In a wide Settings pane the page splits into columns (one column elsewhere). `/settings/downloads/manage` (`AppRoutes.downloadsManage`, `NavService.openDownloadsManager`) is the manager (`DownloadsScreen`) with two tabs, Queue and Downloaded: from 600 wide the header (back and headline on desktop, tabs on their own row) and a toolbar (search, and on Queue the Pause/Resume, Retry and Clear actions) share one centred 1200 measure (`SettingsPageWidth(maxWidth:)`); phones keep the AppBar tabs, put the Queue actions in a bottom bar and, in portrait, the search field in the bottom dock card (`DockFieldCard`, as Settings and Search do; landscape keeps it at the top). From 840 wide Queue rows are a Song / Status table; Downloaded rows get Format and Size columns and a ⋯ menu. `settingsPageAt` keeps the Downloads index row lit on both.
- `/settings/playback/match-flow` and `/settings/playback/match-flow/:flowId/search`
- `/settings/about/changelog`, `/settings/about/privacy`, `/settings/about/licenses` (Navis licence on top, packages grouped by identical licence text; replaces Flutter's stock licence page; Privacy ends with the external Full Privacy Policy row)
- `/settings/desktop` (Window, Keyboard, Navigation and Queue and Info Panel; the two style rows are
  `SettingsChoiceRow`s), `/settings/shortcuts` (key chips at the right, Reset to Defaults asks first) - desktop
  only; other platforms are redirected to `/settings`. `settings_choice_sheet.dart` holds the shared value
  row and its radio-list sheet (a bottom sheet on phones, a popover on wide windows); Sync's interval uses it,
  and so do the Downloads quality and format, the Appearance Auto-preset Looks, the Interface language and the
  onboarding quality, format and crossfade type (DD1 P1): a choice that changes a setting is a value row, never a
  dropdown. `enabled: false` dims a row to 50%, out of reach and announced disabled.

The top-level Settings list renders its groups from one explicit, ordered map
on every layout (phone, tablet, desktop): Server & Accounts (Server
Information, Integrations), Playback (Playback, Equalizer), Library & Storage
(Sync, Downloads, Storage & Cache, Unavailable Items), Look & Feel (Appearance,
Home & Library, Haptics on mobile or Desktop on desktop) and Help & About
(Run Quick Customization, About, always last). Route segments did not change
when pages were renamed (`/settings/cache` is "Storage & Cache",
`/settings/interface` is "Home & Library"), except Themes, now
`/settings/appearance`; the retired `/settings/themes` redirects to it. Unavailable Items is always listed
in Library & Storage; its subtitle shows the waiting count from
`pendingUnavailableCountProvider` when there is one. The retired
`/settings/desktop-window` path redirects to `/settings/desktop`.

`/settings/playback` is one page of `NavisSectionHeader` sections in this
order: Queue (When the queue ends, Album Queue, Liked Queue), Transitions
(Gapless, Cross-Fade), Volume (ReplayGain), Speed & Pitch, Streaming Quality
(Wi-Fi, Cellular, cached copies, prefetch, Fast Seeking where supported),
Lyrics, Scrobbling and the Experimental expander, then the autosave footer
(`playbackSettingsFooterSaving`/`Idle`) and Reset Defaults. `?focus=replayGain`
scrolls to the Volume header.

The retired `/settings/group-listening` path redirects to Server Information
(`/settings/server`) and `/settings/external-services` to Integrations
(`/settings/integrations`); neither is shown in navigation. A location that
matches no route shows a localized not-found page with a Home action.

`appRouterProvider` owns one stable `GoRouter` instance. Authentication and
first-sync phase changes refresh its redirects in place rather than rebuilding
the router: timestamp and catalog-state updates during ordinary sync may
briefly re-evaluate session readiness, but they must preserve the current
location.

`CacheSystemUpgradeService` derives the cache epoch from `PackageInfo.version`
as `major * 1000 + minor` (1.5.0 → 1005), ignoring patch and build numbers.
The cache-renewal gate waits for package metadata and the durable cache-system
marker alongside the authentication phase. A committed profile with any different
epoch (including newer or legacy 0–3 markers) is routed to
`/library-rebuild?reason=cache-upgrade` before onboarding or the normal shell.
A never-synced profile adopts the epoch and continues initial setup, using the
same usable-catalog evidence as initial-login routing. Nothing is stamped while
nobody is signed in: a sign-out that keeps the data keeps a due or interrupted
renewal for the next sign-in to that account. Validated initial
catalog readiness stamps the epoch in its readiness transaction. Package-info
errors or a five-second metadata timeout are logged and skip renewal without
changing the stored marker; unreadable stored markers keep it pending.
The rebuild clears only recoverable library and rolling-cache data, preserves
permanent downloads, listening history, queued scrobbles/feedback, and saved
queue/device-playlist references (see the library-reset policy below), performs
a full catalog scan, and records the new marker only after that scan promotes
successfully. A failed or cancelled rebuild, or an unreadable marker, keeps
the renewal pending until it can be resolved.
Completion goes directly
to versioned onboarding when it is required; otherwise it opens Home. Ordinary
settings updates must not refresh the router.

The same gate (`cacheSystemUpgradeNeededProvider`) first runs
`applyHomeDefaultsOnce`: `cache_system_state` row 2 is the one-time "2.0 Home
defaults applied" marker (value 1006), independent of the epoch row 1 and
untouched by every cache reset. With the marker absent, an install that has
completed onboarding gets `home_section_order` and `home_sections_hidden`
reset to NULL (the defaults) in one transaction with the marker; a fresh
install only records the marker. A failure is logged and retried next launch.

It then runs `applyNowPlayingDefaultsOnce` (row 3, value 1006, same lifetime).
In one transaction with the marker, a settings row that still holds
`now_playing_layout = 'classic'` and `now_playing_background = 'tinted'` with
no selected Look moves to `coverFirst` (Modern) and `artwork`; any other combination,
or a selected Look, is kept. The column defaults are `coverFirst` and
`artwork`; `from123To124` pins `'classic'` for 1.5.x upgraders so this step is
the only place that decides who moves.

Performance Mode (`features/performance/`) keeps two more rows in the same
table, also untouched by cache resets and needing no schema bump: row 4
(`performanceModeId`) is the user's preference (absent is Auto, 1 On, 2 Off;
choosing Auto deletes it) and row 5 (`performanceTierId`) caches the last
device verdict as `checkVersion * 10 + tier` (0 capable, 1 weak), so a cold
start uses it before the check. The check runs after the first frame, reads
the existing `com.navis.app/device` channel, and rewrites row 5 only when the
verdict or `kPerformanceCheckVersion` changed; a missing profile (desktop,
tests) keeps the cached tier. `performanceModeActiveProvider` is true for On,
or for Auto with a weak device, a hot device (moderate on Android, severe on
iOS, cleared after 120 s at light or below) or battery saver; Off always wins.
Auto never writes row 4. While active, `effectiveDynamicAlbumColorProvider`
reads as Dynamic Album Colour off and the stored setting is untouched.

The effects, all wired in `app.dart` and `theme/dynamic_accent_provider.dart`
and none of them stored: while active the app behaves as Reduce Motion with
Dynamic Album Colour off. The builder's outermost layer is a
`MediaQuery(disableAnimations: true)`, so every `MotionPolicy` below it,
`_StartupSessionHold` included, sees instant motion, and
`themeAnimationDuration` is zero. `dynamicAccentEnabledProvider` (the one
reader behind the theme seed, the colour-style fade and the next-cover
prefetch) follows the effective value, so the theme returns to the selected
colour; `_coverColourFetchAllowedProvider` is false, so neither the prefetch
nor `artworkSeedColorProvider` fetches a cover to read its colour (a colour
already cached is still served). The Appearance toggle keeps reading
`dynamicAlbumColorEnabledProvider`, the stored value, and its subtitle reads
"Off while Performance Mode is on" while the mode is active. The control
itself sits on the Appearance root under the three page rows
(`_PerformanceModeOption`): an Auto/On/Off segmented selector on touch
platforms, with a status line under it only for Auto (the active reason, or
"Full effects on this device"), and a plain On/Off switch on the desktop
runtime, where a stored Auto reads as Off. It writes through
`performanceModeProvider.notifier.setPreference` and is a Settings search
entry (`SettingsSearchItem.performanceMode`). On Android the app root
sends `setRefreshRateCap(capped: active)` when the state changes; native
re-applies the cap on resume itself. Both return when the mode ends.

Setup update highlights live in `features/onboarding/domain/setup_highlights.dart`
and `presentation/setup_highlights_provider.dart`. The registry selects the
newest eligible release using the shared changelog semver helpers and package
metadata, ignoring build and label suffixes. A newer highlight release replaces
the group. Highlights survive the next minor release, then expire: the 1.4.x
registry still applies in 1.5.x, but not in 1.6.0+ or a new major. The eight options
are Color Style, OLED for Auto, Night Schedule, Flat Surfaces, Flat areas
(tagged on the first area switch), Album Art Shade, Now Playing
Background and Corner Style; Density is an existing setting and has no New tag.

Schema 97 persists nullable `setup_highlights_seen` (JSON array of stable
`SetupHighlight.storageKey` values), `setup_highlights_seen_release` and
`setup_card_dismissed_release`. Branch-only migrations 93–97 are consolidated
into one guarded `from92To97`; every column guard allows partially upgraded
93–96 installs to finish safely. Versions 91–92 remain unchanged. The legacy
background backfill runs only when `now_playing_background` is newly added.

`pendingSetupHighlightsProvider` subtracts seen options from the current release
and is empty during loading, required onboarding, expiry, or after acknowledging
that release (or a later one). `SetupHighlightsService.markOptionSeen(option)`
atomically adds one key through the existing repository/DAO transaction; it is
idempotent and preserves concurrent option acknowledgements. Unknown or malformed
stored keys do not acknowledge other options. `setupHighlightsCardVisibleProvider`
is hidden when pending is empty or the invitation was dismissed for this release.
`dismissCard()` hides only the invitation. Finish in any mode calls `markSeen()`
to clear all tags for the release; Skip calls it only for non-review setup that
was required at hydration. Fresh installs suppress tags and acknowledge the
release on first completion. All acknowledgement writes are targeted and excluded
from full settings saves; defaults and resets clear them. The clone-only
`POST /v1/presentation/setup-highlights/reset` clears the set and both release
markers in a transaction; the integrations settings dump exposes all three.

A highlight marked `standalone` (`genresPage`, since 1.5.2, and
`loudnessPresets`, since 1.5.3) is outside the
release groups: it never sets `setupWhatsNewRelease`, so it does not replace
unseen 1.5.0 tags, never raises the Home card and is not cleared by Finish. It
is pending for two minor releases after `since` until `markOptionSeen` records
it, and the Library pages group header carries its tag so it is visible while
the group is closed.

The look step shows the appearance options through the same callback-driven
widgets as Settings › Appearance (`settings/presentation/appearance_options.dart`).
Theme Mode, Color Style, Night Schedule and Accent Color are always visible;
Album Art Shade (with Use Cover Color) sits after the accent hint. A "More
appearance options" group (`SettingsCollapsibleGroup`, children built only
while open) holds Use OLED When Dark (Auto only), the Fine-Tune Colors row
(its panel edits the draft and has no preset picker), Flat
Surfaces (with its Panels and Shadows, Now Playing and Text Over Artwork
switches while Flat is on), Corner Style, Density and Now Playing Background,
in Settings' relative order. It starts open when any of them carries a pending
tag (OLED only counts in Auto, the Flat areas only while Flat is on) and closed
otherwise. The step shows the "Scroll for more" hint like the other
steps. Choices write only to the draft that Finish
saves through `SettingsRepository.saveOnboardingChanges`: it compares against
the hydrated entry snapshot and uses existing targeted DAO writers, preserving
unchanged fields written elsewhere meanwhile (including desktop volume). Custom
presets and integration switches likewise write only when changed. The preview
theme mirrors `app.dart`: OLED for OLED mode or Auto with
OLED When Dark at dark platform brightness, and `flat:` from the draft. The
night schedule never switches the preview by time. Options whose
`SetupHighlight` is pending carry a `NewFeatureTag` (`common_widgets/`).
`HighlightedAppearanceOption` wraps each tagged option in Settings and setup:
once at least half of it has been on screen (a `VisibilityDetector`, once per
screen visit) it calls `markOptionSeen`, so only options the user actually saw
lose their tag on the next visit. Tags render from `AppearanceVisitScope`'s
per-visit snapshot of the pending highlights (taken when an Appearance page or the Interface
screen or setup step is entered, which also decides whether the setup expander opens),
so a tag stays visible while the user is on the screen. Hidden options (OLED outside Auto, a closed expander) never
mark. On Settings home `appearanceHasNewOptionsProvider` tags the Appearance row (every
pending highlight whose `SetupHighlight.page` is Colors, Layout or Shape, and
`appearancePageHasNewOptionsProvider(page)` tags each root row: not the Genres page
(Interface) nor Loudness (Playback)), `interfaceHasNewOptionsProvider` tags the
Interface row (the Genres page only) and `playbackHasNewOptionsProvider` tags
the Playback row (Loudness only, and only while ReplayGain is on, since the
label exists only then; `PlaybackSettingsScreen` wraps its form in an
`AppearanceVisitScope` and tags the Loudness label with
`HighlightedAppearanceOption`); `quickCustomizationHasNewOptionsProvider`
tags Run Quick Customization ("Has new options"). OLED does not count while it is hidden. Home shows `SetupHighlightsCard` ("New appearance options")
while `setupHighlightsCardVisibleProvider` is true. Tapping it opens the
onboarding review without acknowledging anything; its close button only calls
`dismissCard`. Home shows the setup card, else the
What's New row, and below it the Integrations notice until that was seen.

When a successful required initial-library build or cache renewal immediately
leads to onboarding, the rebuild route carries only an internal eligibility
marker. It becomes the route-scoped `homeWarmup=1` handoff only after the
catalog has committed successfully.
After onboarding's first frame, that one session resolves the configured visible
Home order and filters, selects no more than six unique first-view covers, and
uses the same key and requested size as their Home surfaces. It uses the normal
bounded Home providers but never starts catalog sync, auxiliary refresh, or
ListenBrainz discovery. Artwork requests run one at a time at background
priority, decode only the first three covers into Flutter's image cache, and
stop scheduling when onboarding exits or the app backgrounds. The handoff is
not persisted, is skipped offline, and never runs for repair, reset, failed,
cancelled, or direct-to-Home flows. It asks no online service either (no
Deezer or Last.fm): the user has not reached the Integrations step yet.

Onboarding has four steps (look, listening, queue and downloads, Integrations)
kept in one draft that Finish saves and Skip discards; the Integrations step is
described under "External integration policy". The screen keeps its size when
the keyboard opens (`resizeToAvoidBottomInset: false`) and pads itself by
`MediaQuery.viewInsetsOf`, so the step list ends at the keyboard. On compact
layouts the header and the actions step aside while the keyboard is up. The step
list and its rows are keyed, and the "scroll for more" hint sits above the list,
hidden while the keyboard is up and once the list is scrolled to (or within 24
dp of) its end, back when scrolled up: inserted into the list it used to shift
the rows, rebuild the focused token field and close the keyboard again. The
token and key fields have their own focus nodes, validate on the keyboard's Done
action, show and hide their value, show errors on the field and are locked while
validating.

### Shell Routes

The app uses `StatefulShellRoute.indexedStack` for persistent navigation. On
non-desktop platforms, shell composition is selected by `resolveAdaptiveShellMode`.
Desktop runtime has only Desktop View and the dedicated same-window Mini Player;
it never renders the phone bottom navigation, expandable player sheet, or tablet
bottom player strip. In the touch `standardRail` shell the 80 px touch rail is navigation only:
the player is the phone `_MiniPlayerStrip` (key `railBottomMiniPlayer`, 64 px,
skip buttons, swipe up expands) pinned at the bottom of the content pane. Now
Playing slides over the whole pane, strip included, and the strip fades out and
goes inert meanwhile; the page keeps its 64 px reserve throughout. The pane
resizes for the keyboard like the bottom-nav shell, so the strip rides above it. Desktop View always reserves its bottom player bar, including
when playback is empty. Its right-side action region is stable from the 800 px
minimum upward: Favorite, Lyrics, Queue, and Mini Player remain directly
visible in a 44 px-target row, with mute and the full volume slider on the row
below. Contextually invalid actions keep their slots and expose localized
disabled semantics rather than changing player geometry. There is no separate
`/now-playing` route.

Favorite, Lyrics, Queue, and Mini Player use the shared `NavisTooltip` hover
overlay, also used by Remote indicators. Their accessible label, enabled state,
and tap action stay on the stable target node. The pointer-transparent bubble
is a visual-only `OverlayEntry`: Material tooltips use `OverlayPortal`, which
can leave stale accessibility children when shown below excluded semantics
on Flutter 3.47.1. Removing or hiding the target removes and disposes its entry;
desktop action tooltips also retain long-press display. Other Material tooltips
remain outside excluded semantics subtrees.

### Navigation Intent

Feature code navigates through `NavService`
(`lib/src/routing/navigation_service.dart`), never raw GoRouter calls. Its
helpers dismiss the keyboard, popup routes (on the current tab's navigator as
well as the root) and the player overlay stack before moving.

- **Drill-in** (`openAlbumDetail`, `openArtistDetail`, `openSettingsPage`,
  `openChangelog`, …) pushes onto the current tab, so Back returns to where it
  was opened. go_router keeps a pushed page on the tab it was pushed from even
  when its path is under another branch (an album opened from Home stays on
  Home).
- **Tab switches** use `switchTab(ShellBranch)`; re-selecting the current tab
  returns it to its root and scrolls it to the top. Re-selecting Library keeps
  its section; re-selecting Search also focuses its field.
- **Library sections** use `openLibrarySection`, which writes
  `/library?section=…`. The shell follows that location into
  `librarySectionProvider` from the router's change notification (never during
  build), so returning to the tab, history, deep links and diagnostics select
  the section named. A Library location without a section keeps the current
  one. The type-to-filter (keys, `Filtering:` badge, dimmed overlay) is the
  shared `TypeToFilter` mixin (`common_widgets/type_to_filter.dart`), also used
  by the artist and playlist detail pages, where it takes keys only while that
  page is the current route. The artist page filters albums, Featured In and
  Top Tracks by title and the playlist page filters songs by title, artist or
  album: touch layouts show a `ListFilterField`, desktop has no field. A
  filtered playlist is a plain list (no reordering) and plays the matches.
  The Liked tab (touch field pinned above the list; its songs play the
  matches) and the Liked Albums / Liked Artists "all" pages (title and artist /
  name) filter the same way. The phone and compact-wide album page opens the
  field from a search icon (phone: the pinned app bar, replacing its title;
  compact-wide: above the song list; both costing no height until used; the
  wide layouts below put the icon in the Songs toolbar) and desktop shows a
  200 px field in that toolbar while typing anywhere still filters: it matches song title or artist, combines with the
  Liked / Downloaded menu, hides disc headers without matches (multi-disc is
  decided from the whole album), and play, shuffle and row taps use only the
  matches; the album menu's playlist and download actions always use all songs.
  The album page's About block is one `_AlbumAboutCard` in every layout:
  collapsed (the default, kept in the screen state so a resize keeps it) it is
  the heading and a one-line preview of the notes, expanded the full notes, a
  credit line and text links to Last.fm and MusicBrainz (no other source). The
  Liked / Downloaded menu is the shared `LikedDownloadedFilterButton`; when it
  hides every song the page says so and offers Show All Tracks. Wide album
  pages (header row) put search, Filters and Refresh in a Songs toolbar above
  the table instead of the app bar. Landscape panes of 800 px or more (window
  height under 0.95 of its width) split into a fixed info column (cover,
  title, artists, Play with the Shuffle / Like / Download / More group on the
  column edge, genres with Rate, About; 340, 360 or 400 px by window width) and
  a scrolling song list capped at 1200 px; portrait and narrower panes keep the
  cover-left header (touch cover 240 px, 200 px under 800 px) capped and
  centred at 1200 px.
  The playlist page uses the same `LikedDownloadedFilterButton` in its app bar
  (accent when a filter is on). Its Liked / Downloaded flags are page-local:
  Downloaded starts from the library-wide Downloaded switch and never writes it
  back. Each active filter shows as a removable pill under the header, the
  count reads "N of M songs" while songs are hidden, zero matches offer Show All
  Tracks, and any filter (or a typed query) turns off reordering.
  The Albums tab (grid and By Year) and the Artists tab get the same touch
  field above their chips and sort row (Albums by title or artist, Artists by
  name); each tab keeps its own text, desktop keeps the typed query, and the
  field hides while the library is empty.
  Client-side list filters match with `searchTextMatches` (accent and case
  folded, `normalizeSearchText`); a query with nothing searchable (only
  punctuation) is no filter. Each page tracks its own active type-to-filter
  session (`libraryTypeFilterOwnersProvider`), and
  `libraryTypeFilterActiveProvider` is true while any page has one, which
  suppresses the text-sensitive transport shortcuts.

  The Library screen's local type-to-filter query persists across section
  changes for keyboard input and clone-diagnostics commands alike. Diagnostics
  can explicitly clear the query with an empty or null `query`; repeated
  queries are new commands, so a query can be reapplied after the UI clears
  it.
- **Page back buttons** use `NavService.back(context, fallback:)`: pop when the
  page has history, otherwise go to the fallback. `returnToLibrary` pops an
  unavailable detail page before switching to Library so it does not linger
  on the origin tab.
- **Mini Player**: links followed from Mini Player (for example the playing
  track's album) first return to Desktop View; when Desktop View is
  unavailable they do nothing.
- `openSearch` (player metadata fallbacks) replaces the Search query and
  records it in search history.

Dialogs and sheets still dismiss themselves with `Navigator.pop`. Transient
result-returning workflows (full-screen lyrics, the Mini Player queue and
lyrics pages, download reconciliation) remain Navigator pages rather than
routes; back closes them like dialogs and history does not record them.

### Back handling

Every back entry point in the shell (Android back via `BackButtonListener` and
`PopScope`, the tab navigators' `NavigatorPopHandler`s, the desktop workspace)
calls one handler, and desktop Escape starts from the same first steps:

1. quick search;
2. the queue (animated close that restores focus to its invoker);
3. a panel inside Now Playing (compact-wide panels, full-screen or inline
   lyrics);
4. Now Playing itself (on desktop this is the stage: `_closeDesktopStage` clears
   the diagnostics override and collapses, never toggles; a modal over the stage
   dismisses itself first);
5. pop the current tab's page;
6. from another tab's root, switch to Home;
7. at Home root, press back twice within two seconds to exit.

Escape stops after step 4 (then closes a root dialog); it never pops pages.
A modal route above the stage, quick search or the queue (settings sheet,
dialog) shadows steps 1-4: Escape returns early and the modal dismisses itself,
so one Escape never closes two surfaces.
iOS detail pages use `CupertinoPage`, so edge-swipe back works.

### Desktop history

`navigation_history_provider.dart` keeps desktop Back/Forward history. It is
created at launch (`app.dart` listens on desktop) and records a
`NavHistoryEntry` (`navigation_history.dart`) for every router configuration
change that shows the tab shell: the whole `RouteMatchList`, its tab and page
keys. Sign-in, onboarding and full-screen rebuild locations are never
recorded; sign-out clears history; at most 100 entries are kept.

A pop that returns to the previous entry moves back through history rather
than adding an entry. Going back to the page directly beneath the current one
pops it (completing its push future, which the Equalizer uses to restore its
origin); every other move calls `GoRouter.restore` with the recorded snapshot,
rehydrating already-completed push completers, so tabs keep their stacks,
pages keep their state and `extra` payloads survive. `go()` is never used for
history. Overlays are cleared before each move, and history is ignored in Mini
Player.

History is driven by mouse buttons 4/5, the configurable Back/Forward
commands (Alt+Left/Right; Cmd+[ / Cmd+] on macOS) and the Back/Forward buttons
at the top of the desktop sidebar, enabled from history state.

Player overlays are logical shell state, separate from their visual exit
transition. When playback becomes inactive, the shell clears the queue and
now-playing overlay stack synchronously, and all back handlers read that live
state rather than a value captured during an earlier build. On phone and medium
tablet layouts, the last active player presentation is retained as an
`IgnorePointer` only until its slide-down animation finishes.

## Adaptive Shell Architecture

The adaptive shell is the central coordination surface between platform, window size, and input
modality. Its implementation lives in `lib/src/routing/desktop_layout.dart` and
`lib/src/routing/app_shell.dart`.

### Layout Classification

Non-desktop width buckets are resolved by `resolveAdaptiveLayoutClass`:

| Width threshold | `AdaptiveLayoutClass` |
|---|---|
| ≥ 840 dp | `tabletExpanded` |
| 600–839 dp | `tabletMedium` |
| < 600 dp | `phoneCompact` |

The breakpoints are the constants `kAdaptiveMediumWidth` (600) and
`kAdaptiveExpandedWidth` (840) in `routing/desktop_layout.dart`; use them
instead of literal widths.

Desktop uses a separate classification:

| Width | `DesktopLayoutClass` |
|---|---|
| 800–1007 dp | `compactDesktop` |
| 1008–1599 dp | `standardDesktop` |
| ≥1600 dp | `ultraWideDesktop` |

The desktop sidebar has its own gate and does not follow these classes: the
shell (`_kDesktopFullSidebarFrom`, 1100 dp, in `app_shell.dart`) shows the 240
sidebar from 1100 dp and the 72 icon rail below it, so `DesktopLayoutClass`
keeps driving only the pages that already read it.

Desktop window height has its own bands (`DesktopHeightClass`, from
`resolveDesktopHeightClass` / `desktopHeightClassOf`; constants
`kDesktopShortHeightBelow` 760 and `kDesktopTallHeightFrom` 960). The album,
playlist and artist headers use smaller covers (album 140 / 200 / 260,
playlist 140 / 200 / 220, artist hero capped at 200 / 300 / 420). The album
header is the first sliver of the page's scroll view, so it scrolls away with
the tracks. Phone and tablet layouts ignore the height band, and the desktop
player bar no longer reads it.

The persistent desktop player bar spans the window bottom and is built from
three clusters inside a group of `width - 32` dp (16 dp inset each side, no
centred island): the left cluster starts at the left inset, the right cluster
ends at the right inset and the transport stays centred, so wide windows grow
the side columns only. `desktopPlayerBarClusters(width, actions:)` (`desktop_layout.dart`, pure)
returns the group, centre and side widths, the right cluster width, the
transport slot width and whether the right cluster fits one row; `actions` is
the action-row button count (6 with casting, else 5). Left: 48 dp cover and the
title / artist text, with a 12 dp end gap so it never runs flush against the
transport. A song with several artists shows them on that one artist line as
separate links (`ArtistLinksLine`) with "+N" for those that do not fit, which
opens Track Info with all artists open; one-artist songs and radio keep their
own line. Centre: seven transport slots (EQ, Instant Mix, previous, Play, next,
repeat, speed; radio keeps EQ, Play and Stop on slots 1, 4 and 7), 40 dp tall,
over the seek row, so Play sits on the window axis. Right: the actions and the
volume control, flush to the group end. At 1204 dp and wider (1124 without
casting) the right cluster is one row (actions at 40 dp, then mute and a 96 dp
slider); below that it is two rows (actions at 32 dp over a dense mute and
slider row of 36 dp). Every width from 700 up satisfies `right <= side`.
`DesktopPlaybackProgress.playerHeight` is the bar height: 72 dp at text scale 1
in every band, growing only when the text scale needs more room; the right
cluster then centres vertically. Below 700 dp wide the bar is not built.

### Shell Composition

`resolveAdaptiveShellMode` maps layout class + runtime + orientation to a shell mode:

- **Desktop runtime, Desktop View** → desktop workspace with persistent side navigation and bottom player
- **Desktop runtime, Mini Player** → dedicated playback surface. The desktop
  workspace, including the tab shell, stays mounted but hidden (offstage,
  tickers off, focus excluded, laid out at the last Desktop View size) once
  Desktop View has been shown, so returning restores every tab's pages. Page
  shortcuts (tab switches, search, queue, history) are ignored in Mini Player.
- **Tablets (shortest side ≥ 600 dp), ≥ 840 dp wide** → standard rail (the
  fixed 80 px touch rail), whatever the aspect ratio
- **Tablets, 600–839 dp wide** → bottom navigation bar (the Sidebar on medium
  screens setting is retired)
- **Phones in landscape, ≥ 840 dp wide** → standard rail when the rail fits the
  height, otherwise the compact icon rail (compact-wide)
- **Phones in landscape, 600–839 dp wide** → the compact icon rail when the
  rail does not fit the height (`height - safe.vertical < 480`), otherwise the
  bottom navigation bar; below 600 dp wide always the bottom bar
- **Phones in portrait with a wide side system strip** (`max(viewPadding.left,
  viewPadding.right) >= 48`, `kSideStripMinInset`, such as the folded iPhone Duo
  cover) → `sideStripNav`: the bottom-bar shell without the bar, and the same
  compact icon rail as a vertical pill inside the strip (see below). Needs
  `height - viewPadding.bottom >= 464` (168 status reserve + 216 pill + 64 mini
  player + 16)
- **All other cases** → bottom navigation bar

Only short viewports get compact-wide; a 16:9 tablet, or a car display of the
same size, uses the standard rail. Compact-wide takes the bottom inset from
`viewPadding.bottom` only (the old top-inset proxy for car bars was removed in
#758: Android Auto projection never renders this shell and AAOS reports its bar
as a bottom inset). While the mini player shows, the strip owns the bottom inset
and `_ConsumedBottomInset` zeroes it for the pane above, so no page adds a
second gap. The compact-wide strip is `kMiniPlayerHeight` (64) plus that inset
(48 dp art, one line pair at the compact text size, 48 dp tap targets). Compact-wide
only resolves when the shortest side is under 600 dp, so this covers landscape
phones and short car displays alike (owner decision, #758 P4). The shell and
`resolveAdaptiveContextFor` pass `viewPadding` (not `padding`) to the resolver,
so an open keyboard, which zeroes the bottom padding, cannot flip the mode.
In compact-wide the shell pads its rail+pane row by the left and right insets
and wraps the rail and the pane in `SideInsetsConsumed`, which removes them from
`MediaQuery.padding` (`viewPadding` stays, so `bareSideInsetsOf` still finds the
band side). Nothing below pads them a second time: a page `SafeArea`, or a
horizontal shelf `ListView`, which pads its scroll axis by `MediaQuery.padding`
(#758). The car Now Playing adds none of its own (the desktop Mini Player, which
reuses that layout outside the padded row, still does), hides the format pills below 400 dp high, and the
compact mini player strip grows by the real bottom inset (a home indicator or a
Duo strip) with its content above it.
The shell does not resize for the keyboard there, so the page keeps the full
`viewInsets.bottom` while its bottom edge already sits above the mini player;
`_ConsumedBottomInset` (`app_shell_support_widgets.dart`) takes that height off
the inset (0 while Now Playing is expanded), so a page `Scaffold` or sheet does
not count it twice. Search drops its filter chips and offline banner below
200 dp of body height (`_kSearchFiltersMinHeight`) so the bar and results fit
a short window with the keyboard up. The guard is in the shared tablet-class
branch of `search_screen.dart`, so it also applies to tablet and rail windows.
An active filter chip is hidden with the others while the keyboard is up in a
short window; the filter itself stays set and the chips return with the
keyboard.

While Now Playing is open in compact-wide, a full-screen `NowPlayingBackdrop`
(`compactWideNowPlayingBackdrop`) sits under the padded rail-and-pane Row, so
the artwork backdrop runs behind the rail and the cutout and system-bar strips.
Its opacity and the fade of the rail's `surfaceContainerLow` background to
transparent (`_RailSurface`) follow the sheet's progress (`_playerSheetProgress`),
so collapsing restores the rail colour smoothly. Plain and Flat backgrounds go
through the same widget, so the rail then shows the matching flat colour. The
pane (`drawsSurface: false`) paints no backdrop of its own, only the artwork
scope for text colours, so there is no seam at the rail edge. A cover that
fails to load is reported through the `artworkFailedKey` notifier the shell owns
and both backdrops share, so the pane's scope drops to the tinted text colours
along with the shell layer. Portrait and desktop layouts are unchanged.

`sideStripNav` keeps everything in the bottom-navigation branch (the I27b
`SafeArea` and `ConsumedRightInset`, the full-width mini player, the player
sheet, the queue overlay, the bar-flash seeding) and only sets
`bottomNavigationBar` to null. `_BottomNavInset` then reports the system bottom
inset instead of bar + inset, so the page area and the sheet stop above the home
indicator. The pill is a `Positioned` entry of the shell stack, after the sheet
and before the queue overlay, on the physical side that has the inset (an RTL
locale does not move hardware), `kSideStripStatusReserve` (168 dp) below the top
so it clears the camera, clock and wifi icons. It reuses `_BottomNavReveal` (it
hides and ignores pointers while Now Playing opens) and `_CompactIconRail`, so
the `compactRailNavTile-$i` keys, tooltips, semantics and the diagnostics
`/v1/presentation/tab` path are the same as in compact-wide. OS-level taps in
the strip below 160 dp reach Flutter and do not trigger scroll-to-top (checked
on the iPhone Duo simulator).

The pill sits in a `LayoutBuilder` over the body. The keyboard shrinks that
body (this shell resizes for it, unlike compact-wide), and the pill is not built
while `kSideStripStatusReserve + kSideStripPillHeight` does not fit above the
mini player. Like a phone's bottom bar, it goes under the keyboard and returns
when the keyboard closes.

Foldable and tablet fixes (I27, 1.5.2): a layout class change (fold, unfold,
rotation across 600/840 dp) rebuilds the Library page subtree. The plain
scroll views (albums, liked, artists grid, playlists) carry `PageStorageKey`s
and restore their offset. The albums and artists grids also pass a
`GridScrollAnchor` (kept in the library `State`, written during layout) to
`ResponsiveContentSliverGrid`: it tracks the first visible item, and when the
column count or row height changes under a restored pixel offset (I33) it
jumps once, post-frame, so that item leads the first row again. The positioned
lists (artists, years) cannot use
one, because it restores a pixel offset relative to the last jumped-to item,
so the library `State` keeps their first visible index and passes it as
`initialScrollIndex` (genres start at the top). A Now Playing pane beside the
rail (`wideEmbeddedMode`, compact or standard width, not desktop runtime)
keeps its own layout, label and scroll fallback but takes its cover size from
`NowPlayingPhoneLayout.compute`, budgeted as a normal-tier body with the label
and its roomier gaps reserved, so the controls are never pushed off a short
pane. The album page caps its cover hero at 45% of the viewport height outside
phone form factors. Widgets that float at the right edge (artist/year/genre
rails, the mini player's buttons, the Playlists and Radio buttons) clear a
right system strip such as the iPhone Duo cover screen's, via
`rightSystemInsetFor`; compact-wide pads its content by that inset already (and
consumes it from `MediaQuery`), so it returns 0 there.
The Library artists grid highlights the letter whose section header is within
`_kArtistGridActiveLetterOffset` (48 dp) of the grid's own top, measured with
`localToGlobal(ancestor: <viewport>)` because the grid starts at a different
screen height on every layout, and recomputes on `ScrollMetricsNotification` so
a fold or column change without a scroll keeps the rail on the shown letter.
The grid keeps its pixel offset across a layout change, so a different column
count shows different artists; the rail follows what is shown.

Round 2 (I27b): the shell owns the horizontal safe area. The phone
bottom-navigation branch and the standard rail branch wrap the page content in
`SafeArea(top: false, bottom: false)`, so a right system strip or a notch
never sits under a page, and `SafeArea` removes the consumed padding from
`MediaQuery` for the pages (the in-page `rightSystemInsetFor` calls return 0
there). The player sheet, the bottom bar and the compact-wide `Padding` path
are outside it. The rail's own `SafeArea` takes no left or right inset. The
rail-mode Now Playing layer is clipped to the window (`ClipRect`), because its
collapsed slide is a paint transform; it supplies the bottom `viewPadding` the
pane `SafeArea` used to, and the rail beneath it is inert while it is open.
Touch Library (phone and tablet) has no tab bar: the header is the current
page's name as a picker button (`library_page_picker.dart`, a part of
`library_screen.dart`; a bottom sheet on phones, a `MenuAnchor` popover on
tablets, rows from `visibleLibrarySectionsProvider` plus Edit Pages), a row of
dashes with an accent pill, and the existing `TabBarView` as a bouncing swipe
pager. The header follows the `TabController` (a picker tap shows only the old
and new page titles, a drag cross-fades neighbours); the route and
`librarySectionProvider` still sync through the controller tick, written once
when a picker animation ends. Desktop keeps the sidebar sections or the toolbar
tabs, and short windows keep the tab bar. On a short window
(`AdaptiveContext.useShortHeightChrome`: height under 600 dp on a phone
or tablet runtime, taken from the window so the mini player and keyboard do not
flip it) the Library page drops its title (toolbar height 0, in the phone and
tablet branches). Every Library page has one toolbar row (`library_toolbar.dart`):
on touch `LibraryToolbar` shows the page's unfiltered count
(`librarySectionCountProvider`), a search icon that turns the row into the
page's own filter field, and the page's controls: a Filters funnel
(`LikedDownloadedFilterButton`, with sort options on Albums and Genres; active
filters fill it and show as removable chips under the row), the Albums and
Artists List/Grid switch, and a bare plus for New Playlist and Add Station
(hidden while Radio's empty state offers Add Station). The row stays one row on
short windows. On desktop `LibraryDesktopPage` puts the title, count, a search
field that shares the type-to-filter query, Liked and Downloaded pills, sort and
the List/Grid pair (labelled New Playlist / Add Station buttons) above the page;
list content and its toolbar stop at 1200 and centre, grids use the full width.
List mode (`library_list_rows.dart`) is 64 dp two-line rows on touch, two
columns from 900 dp, and a table on desktop whose Title, Artist and Year headers
map to the existing album sort orders. The Artists mode persists in
`artistViewMode`; the Albums mode is session-only. Search Top Results
put the relatives beside the hero only in a section at least 560 dp wide, and the album
hero takes its width from the page, not the screen. `ExpandablePlayerSheet`
sets an expanded start value before it listens, so mounting expanded reports
its progress after the frame instead of during build.

Selected destinations use filled icons on the bar and rails. When the sidebar
or rail cannot show the Library section links (phone bottom navigation, the
compact rail, the touch rail, icon-only or auto-hiding desktop sidebars, or a
rail too short for them), the Library page shows its own page navigation (the
title picker and swipe pager, or a tab bar on a short window or the toolbar of
a desktop without sidebar sections);
`LibrarySectionNavigationScope` carries the sidebar's decision, which the
sidebar reports after layout.

The desktop workspace gives pages the whole area beside the rail: it adds no
inset of its own, so each page owns its gutter (24 px, `NavisSpace.xl`; the
Now Playing stage is full-bleed). Sidebar styles are stored as `compact` (shown
as Default, the default), `comfortable` (the retired Large style, read as
Default) and `icons`. A Default sidebar is 240 px wide with 40 px rows from
1100 dp and a 72 px icon rail (48x44 tiles) below it; `icons` is always the
rail. Schema 109 moved profiles still on the old `comfortable` default to
`compact` once.

The desktop Now Playing stage (N5a) replaced the lyrics overlay. It is
`NowPlayingScreen(desktopStage: true)` in the workspace's page area (everything
beside the rail and above the window bottom), built by `AppShell` when
`playerSheetExpandedProvider` or the diagnostics `player-overlay` override is
set (`showDesktopStage`). Clicking any cover on the player bar opens it (the
bar's Lyrics button opens it on lyrics, `_openDesktopStage({lyrics})`); the
chevron, Esc and the Mini Player button close it. N5b renders the stored
`nowPlayingLayout` as three forms, picked by `desktopStageForm` from the stage
body's width (window minus sidebar and docked panel): Classic is Side by side
(`desktopStageGeometry`: cover left, Classic column right; radio has no action
row, so its volume row spans the column); Modern is Backdrop (a centred
cover, the controls in one centred group beneath); Up Next is
three columns (cover, controls, Up Next list of up to 10 rows) from 1400 px,
Side by side with the list folded under the controls from 860 to 1399, and
hidden for radio and while the Queue panel is shown
(`NowPlayingScreen.upNextHidden`, set by `AppShell` for the docked or floating
Queue tab). Any stage under 860 px wide stacks like Backdrop. The
Mini Player window and legacy desktop paths stay Classic.

Lyrics mode (N5c) is a mode of the stage, not an inline swap: the bar's Lyrics
button, the stage's Lyrics action or `initialShowLyrics` turns it on, the
Fullscreen Mode Lyrics setting is ignored there (the stage is already full) and
radio never shows it (a song to radio change also clears the flag).
`_StageLyricsSwitcher` crossfades the rest body out and the lyrics body in
(`MotionPolicy.tint`, a 12 px rise, instant under Reduce Motion). One body
serves every stored layout (no Up Next): `_desktopLyricsBody` places the
lyrics, the cover and the title block from `desktopLyricsGeometry` in body
pixels (the area under the 56 px top bar), the Classic rest cover coming from
`desktopStageRestCoverRect`. Lyrics Style (`lyrics_mode_style`) picks the look.
Cover (default): the cover shrinks in place (8 px steps, 240 to 600, big
from a 1400 px stage) with the title block and info chip under it, lyrics beside
it and a 72 px strip (`DesktopPlaybackProgress.playerHeight`) with the transport,
a seek bar with inline times, the actions and the volume; under a 912 px stage
the cover gives way to a header (title, lyrics at x 48). Immersive: no cover,
lyrics over the Artwork backdrop (`NowPlayingBackdrop.forceArtwork`, reported
by the body after the frame; the stored Background is never written) and an 80
px strip with a 48 px cover, title, a centred quiet transport over the seek bar
and the actions, so Settings opens with the quick toggles. Cast stays in the
top bar in both styles. On touch (N4) the same body serves landscape windows where the side
panel fits (`touchSidePanelFits`, 1200 px and wider, not portrait): the screen
computes `touchLyricsMode` from the window, not the body: opening the 400 px
Queue and Info panel keeps the mode and only narrows the body, which drops the
cover for header mode under 912 px (880 at 1280) while a 976 px body (1376)
keeps a 304 px cover. It passes it to `_NowPlayingBody` and every tablet return (Classic, Modern) goes through `stageOut` with the swipe detector on the rest
body only, so a drag scrolls the lyrics. Modern reserves the status bar
and top bar above its lyrics body. The strip has no volume (hardware buttons
own it) and its Queue action opens the host's panel; its actions are 48 px and its
transport buttons at least 44 px. Fullscreen Mode Lyrics is
ignored there. `_showLyrics` survives rotation only where the shell keeps
the same host mounted (an iPad 13 inch, 1376x1032 to 1032x1376, where portrait
shows the inline cover swap). On a 1280x800 Android tablet the portrait window
uses the bottom-nav sheet host and landscape the rail host, so Now Playing
remounts and the lyrics state resets (unchanged by N4); portrait and the
narrower tablets keep the inline cover swap. `touchLyricsModeDevice` (shortest side 600 and up,
landscape panel fit) shows the Lyrics Style row on such tablets in either
orientation. The strip never scales its buttons: below 916 px (Immersive 948) the
volume becomes a 40 px mute button, narrow Immersive drops the title text, and
under 656 px the seek bar moves to its own 40 px row above the controls. The
mode ends with the playback (the next song starts at rest). While it is open the bar slides down
and unmounts (`_DesktopWorkspace`, `MotionPolicy.surface`, instant under Reduce
Motion; `ExcludeFocus` while it moves). Esc priority: a modal over the stage,
quick search or the queue (it dismisses itself and nothing beneath it closes),
then quick search, the queue overlay, lyrics mode (back to the rest stage), then
the stage. Closing the stage clears the lyrics-open flag, so a later open
(equalizer restore, diagnostics) starts on the cover. Entering Mini Player (the gate's button or the mode
flip) closes the stage first. Notices sit at the window bottom while it is
open.

The tablet rail (touch, standard rail, shortest side >= 600 dp, from 840 dp
wide) is `_TouchRail`, a fixed 80 px column: four destinations (Home, Library,
Search, Settings) as a 56x32 pill with the label under the icon, Home from the
top at 28 px and Settings pinned to the bottom. It ignores the sidebar style
setting (a stored `desktopNavbarStyle` is not read on touch), shows no inline
Library section links (the Library page's own title picker carries them) and has no
auto-hide, peek strip, history controls or indicator animation: a tab switch
is instant. Phone-form-factor and compact-wide rails keep their own widths.
Under Reduce Motion the shell's own transitions are instant: rail and
bottom-nav player slides and fades, the compact-wide inset, the bottom-nav
reserve, the NavigationBar indicator, the desktop sidebar width/autohide.

With auto-hide the layout always reserves the 72 px icon strip and
`DesktopNavigationPresentationScope.iconsOnly` stays true. The rail is laid out
expanded and clipped to the strip while closed (icons, lock and tiles never
move between the states; Back/Forward and the labels start past the strip, and
Library section links are left to the Library page). Hovering for 120 ms, or the
keyboard expand request, widens the clip over the page (220 ms open, 180 ms
close) with a right-edge shadow, so pages never reflow. It closes when the
pointer leaves and as soon as a destination, Library section or playlist is
chosen (the new-playlist button closes it before its dialog opens). Rows past
the strip are kept out of focus and semantics while it is closed, so Tab never
walks into hidden rows.

Under the destinations the desktop sidebar lists playlists while Page
Visibility shows Playlists (`_SidebarPlaylists`): the same list as
Library › Playlists (`playlistLibraryItemsProvider`, watched only while the block
is built: yours, the server's weekly and Trending mixes under "Made for You",
then others', with the Library section sub-headings when more than one group
shows), under a "Playlists" header with a new-playlist button, then a lazy list that scrolls on
its own beneath the fixed destinations. Playlist rows use `PlaylistCoverThumb` (shared
with Library › Playlists), mixes their Library covers, and open the playlist through
`NavService.openPlaylistDetail`. The 72 rail shows 28 px covers with tooltips and
a pinned "+" tile. Loading and error keep the last rows with no spinner; an empty
profile shows the "No Playlists Yet" row. The block only takes the room the
destinations and inline Library sections leave over; it never counts toward
`librarySectionsFit`, and a scrolling rail or too little room omits it.

### Offline glyph

There is no offline banner and no top inset to manage. While a signed-in
session's server is confirmed `offline` (never `checking`), `OfflineGlyph`
(`lib/src/routing/offline_glyph.dart`) shows a cloud-off glyph. It is a fixed
40 dp box (`OfflineGlyph.reserve`) that is always laid out and empty when
online, so the glyph fading in or out never moves a title, icon or destination
around it; headers reserve that 40 dp at the title's trailing end. The desktop
sidebar holds it in its own 40 dp strip under the destination list (touch
headers adopt it page by page).

- Tap calls `ServerReachabilityController.retryNow()` (joins a running check;
  the status stays `offline` until it finishes) with a spinner in place of the
  icon, and opens the details card (`showDesktopAnchoredPopover`, 320 dp) if the
  server is still unreachable. Taps during a retry are ignored. Long press,
  secondary click, Shift+F10 and the context-menu key open the card directly;
  semantics expose "Retry Connection" plus a "Show Offline Details" action.
- `offlineArrivalProvider` is true for 2.6 s after each outage starts, so the
  "Offline" label shows once per outage, not on every page that mounts a glyph.
- The shell announces "Offline" to screen readers on `-> offline` and raises the
  "Back Online" notice only on `offline -> online`; when that category is muted
  it announces "Back Online" instead.

### Notice categories and muting

Routine confirmations pass an optional `AppNoticeCategory` to `showAppNotice`
(`app_notice.dart`); errors and action-needed notices stay uncategorised and
always show. Schema 131 adds `app_settings.muted_notices` (comma-separated
category names, default `downloadComplete`, unknown names ignored on read;
`AppSettingsModel.mutedNotices`, written by `SettingsRepository.setNoticeMuted`).
The shell copies the set into `AppNoticeController.muted`, the one place a
muted notice is dropped.
Settings > Notifications (`NotificationsSettingsScreen`, `SettingsPage.notifications`,
Look & Feel row, searchable per toggle) has one switch per category, grouped
Connection, Playback, Library And Downloads, App; each switch writes only its
one category through `setNoticeMuted` (atomic, so quick toggles never overwrite).

In-app download notices come from `DownloadService.downloadNotices`
(`DownloadNotice`, `downloadNoticeProvider`, listened in `AppShell` like
`folderNotices`). A "N Songs Downloaded" notice (`downloadComplete`, muted by
default) is emitted once per drained batch: when the last worker finishes, no
item is still queued and at least one download finished since the last event.
A final background failure (retries exhausted) emits a `downloadFailed` notice
with the plain-language reason and a View action to the Downloads page. That
notice closes when the queue (`downloadQueueProvider`) goes from some failed
rows to none, by retry or removal; other notices are left alone. Folder
holds keep their own uncategorised folder notice. Android system notifications
are unchanged and ignore the mute switches.

### AdaptiveContext

`AdaptiveContext` is a value object (with value equality, so its scope only
notifies on real changes) computed once per `AppShell` layout pass and propagated
downward via `AdaptiveContextScope`. It exposes:

- `desktopRuntime` — true on Linux/macOS/Windows
- `desktopWide` — true for the desktop workspace; retained as a compatibility capability flag
- `desktopLayoutClass` — the `DesktopLayoutClass` bucket (narrow / standard / wide)
- `adaptiveLayoutClass` — the shared `AdaptiveLayoutClass` for non-desktop breakpoints
- `useCompactWideLandscape` — compact landscape mode flag for phone-wide layouts

Feature screens call `AdaptiveContextScope.maybeOf(context)` to read the context without
triggering rebuilds on unrelated dimension changes.

### AdaptiveInputPolicy

`AdaptiveInputPolicy` separates capability decisions from layout decisions:

- `enableDeterministicTraversal`
- `enableEscapeOverlayPriority`
- `enableDesktopPointerAffordances`
- `enableSecondaryClickMenus`
- `enableDesktopCommandShortcuts` (desktop runtime, or any non-phone form factor:
  tablets with a hardware keyboard get the desktop commands; iPadOS uses Cmd like
  macOS, Android uses Ctrl)

The policy is resolved from `AdaptiveContext` by `AdaptiveShell` and propagated via
`AdaptiveInputPolicyScope`. This allows feature screens to adapt their affordances
independently of layout decisions.

`enableDesktopPointerAffordances` and `enableSecondaryClickMenus` are on for the desktop
runtime and every non-phone size (shortest side >= 600), so a trackpad or mouse on a tablet
gets the anchored context menu on secondary click and the hover Play button on album cards.
Long-press keeps the bottom sheet. Menus and cards read them through
`secondaryClickMenusEnabled(context)` / `desktopPointerAffordancesEnabled(context)`, which fall
back to `isDesktopRuntime` outside an `AdaptiveInputPolicyScope`.

### Collection pane geometry

`routing/content_layout.dart` owns pure geometry for bounded album/artist grids,
preview capacity, track-row modes, and station cards. Geometry takes the usable
content pane after navigation and padding; shell classification remains owned
by `AdaptiveContext`. Album and artist grids have no column ceiling: wider
panes add cards while minimum and maximum extents bound their size. Spare width
centers the grid, while sparse final rows retain leading alignment.
`ResponsiveContentSliverGrid` builds collection cells lazily and reserves
measured two-line artist labels at the current text scale. The artist tile has
no inner padding, so its avatar fills the cell and the grid gap is the only
gutter, as for album covers. The Library's Genres tab shows uniform
`ContentLayout.genres` cards (220-260 px wide, 92 px tall at normal text) in
rows from 600 px wide and a list below that.
`LibrarySortFilterRow` insets by `ContentLayout.padding`, keeps the filters on
the leading edge and a fixed-width (up to 280 px) sort at the trailing edge,
and stacks them on narrow panes or large text.

Schema 81 adds `grid_artwork_size` (`auto`, `small`, `medium`, `large`) and
`home_recommendations_auto_advance` (default false). Migration translates the
legacy `album_grid_density` once: null/invalid → Auto, 1/2 → Large, 3 → Medium,
4/5 → Small. The legacy column remains for compatibility; current collection
grids use artwork size. Auto and Medium share the recommended geometry.
Schema 122 adds `home_recommendations_interval_seconds` (3/5/8/12, default 8),
the You Might Like auto-advance interval.
Settings remain installation-local. Targeted updates and full settings drafts
must preserve both new fields.

Home's recent-liked source watches the complete existing recent order; preview
callers filter downloaded content before deriving two screenfuls from pane
capacity. Liked uses one artist shelf and one album shelf before songs, and
keeps Play/Shuffle beside the song section even when only album tracks are
liked. `ContentShelf` preserves its controller on resize and shows pointer
arrows only when more content lies in that direction. Liked Albums suppresses
only its Next arrow's visual tooltip through `showNextTooltip: false`; its
localized accessible name and keyboard/paging behavior remain intact. Other
Home sampling limits remain unchanged. Album pagination checks the post-layout viewport
buffer as well as scroll events, including zero scroll extent, and stops on
loading, errors, incomplete responses, or collection exhaustion.

`AdaptiveTrackRow` and `AdaptiveTrackHeader` share pane/text-scale column
geometry. Compact rows stack metadata, medium rows separate Artist, wide rows
separate Artist and Album. Desktop columns reserve duration outside trailing
actions. Compact touch rows (phones; compact mode with
`desktopRuntime` false) always place the formatted duration at the end of the
secondary metadata line, retaining leading artwork/numbers and 48px action
targets beside a flexible text block. The title takes up to two lines
(`MarqueeText(maxLines: 2)`, never a marquee, also on the playing row, which
keeps its primary colour and marker) and the row reserves them:
`trackRowReservedHeight` is the larger of the caller's `minHeight` (default the
Density's 64 or 52) and the padding plus two title lines, the secondary line and
a badge line, measured with `textLineHeight` (the same style merge, strut and
text scaler `MarqueeText` lays out with). That is 72 at text scale 1 with
Comfortable Density and grows with the scale, so short and long titles give
equally tall rows, also when the controls stack below the text, a Remote row
puts its duration on a separate line, or only some rows have a badge
(`reserveBadge`, Artist top tracks): the text block keeps a minimum height of
`trackRowReservedContentHeight` plus the separate duration line, and the
controls row comes on top of it. Loading skeletons
(`ShimmerListTile(songRows: true)`, `trackRowSkeletonHeight`) take the same
height; the Home hero row and Home song lists on tablet, desktop, wide Home
and compact-wide landscape pass `twoLineTitle: false` and keep one line and
today's heights; phone Home song lists use two lines (72 tall, like Library). Long metadata truncates first; Remote labels, duration and badges may
use additional lines inside that block. Controls move below only when the
remaining text area is narrower than 96px scaled by the current text scaler,
and align to the trailing edge. A row with actions and the default padding
shrinks its end inset to 4 so the more glyph sits 16px from the edge; explicit
paddings keep theirs. Desktop rows (compact mode included), medium and wide
modes keep one-line titles, the inline duration arrangement and the Density
minimum height. Headers
appear only for full collections. Numbered collections set
`numberColumnExtent` to label their existing numeric area with `#` and the
accessible description Track number: 32px for album/playlist/weekly
lists and 30px within the 82px Artist Top Tracks leading area. Artwork-only
lists leave it null, and compact headers stay hidden. Specialized callers
retain their queue and playlist occurrence callbacks. Artist previews explicitly
reserve 96px of action width.
Downloaded library rows use the same presentation; transfer progress is separate.

Phone song rows (compact touch layouts; desktop keeps `SongDownloadStatusIcon`
and its actions) show download state with `SongDownloadStatusGlyph`, a
non-tappable 14 dp mark passed as `AdaptiveTrackRow.downloadStatus` and drawn
inline on line 2 before the artist: a filled circle with a down arrow
(`Icons.download_for_offline`, success colour) once downloaded, a progress ring
with a small arrow while downloading, a still dashed ring while queued, nothing
otherwise (rolling-cached songs included). The glyph reads
`songDownloadStateProvider`; Download and Delete download live in the ⋯ sheets.
The mark carries its own 4 dp end gap, so a hidden one costs nothing and only
the line-2 text shifts: the title, row height, duration and ⋯ never move, and
a compact touch row's actions take their natural width, ignoring `actionExtent`.
Medium and wide touch rows keep the mark in a 48 dp box inside `actionExtent`,
so `AdaptiveTrackHeader` alignment never changes. Genre, search, match-flow and Downloads rows
never had the button and show no glyph; Home recommendation rows pass one.
Rows without secondary text show the mark only when they are two-line rows (it
is then alone on line 2); one-line rows without artist or album show none, and
remote rows never show it.

Desktop recommendation artwork and previews are bounded; narrow desktop panes
use the existing cover card while retaining selected identity. Touch recommendations
are manual by default. The opt-in controller advances after eight eligible seconds
and pauses at least ten seconds after interaction. Home activity, route/modals,
quick search/player overlays, lifecycle, reduced motion, dragging and at-least-half
viewport visibility gate a single timer. Desktop remains manual. Data refresh
retains a stable item or chooses the nearest remaining index.

`DesktopPlaybackProgress` always presents elapsed/total times for ordinary media,
including seek previews. Measured labels sit beside the seek bar or below it;
long scaled labels can occupy separate lines. Unknown duration uses `--:--`;
radio displays LIVE. Accessibility can grow the normal 116px player without
altering transport-button sizes. Radio uses lazy bounded 280–360px station cards
(single full-width column in narrow panes), scaled name space, a safe hostname,
play/stop controls and explicit Now Playing text. Full credential-bearing stream
URLs remain playback inputs and are never displayed in cards.

The [responsive layout plan](history/completed-plans/Responsive_Layout_Overhaul_Plan.md)
records the completed implementation and validation evidence; implementation
is not a claim of native Android Automotive support.

### Desktop window modes

`DesktopWindowController` owns `desktop` and `miniPlayer` modes above the
router-backed shell so branch stacks and playback survive mode changes. The OS
minimum is 560×360 logical pixels. Desktop View is valid at 800×600 or larger;
Mini Player defaults to 720×405 and uses both usable width and height to choose
its centered, constrained composition. Every Mini Player entry starts at that
canonical size while retaining the last Mini screen position; manual resizing
is allowed only for the current Mini session down to 560×360. The wide window
(≥ 680×340) is `NowPlayingScreen(miniPlayerWindow: true)` in compact-wide mode:
the art pane is only as wide as the cover (the rest goes to the controls
column), the transport spans the seek bar on the 7-slot grid (`spanColumn`,
scaled down if the column is under 360 px), and the title starts at the column
edge with 80 px kept clear of the Pin/Return cluster. The volume ends the one
secondary row (`NowPlayingActionRow.denseTrailing`: 4 px between the buttons,
the volume at least 120 px; the 390 px column at 720×405 holds 5 buttons plus
it, 4 buttons with room to spare). If it cannot fit (five buttons at 680×360)
the buttons take the slot grid across the column with the volume full width
under them, and a radio, with no action row, keeps the volume on its own row.
The tight window (`_DesktopMiniPlayerTightPlayback`) puts
Play on the controls column axis with Previous (an empty slot for a radio),
Next or Stop and More in equal slots, start-aligned metadata and 24 px gutters;
its volume slider ends on the seek track's end. Both draw the cover in Floating Shape (`ArtworkShapeRole.miniPlayer`). Pin and
Return are 32 px translucent discs in 40 px hit targets. A window-manager
size below 560×360 is blocked and automatically restored to 720×405. A 400 ms
settled resize across the Desktop boundary blocks the invalid surface and
requests an explicit mode decision. The last valid Desktop bounds, previous
maximized Desktop state, Mini position, and optional Mini Player
always-on-top preference are stored in `window_state.json` v3. Navis always
starts in Desktop View, restoring those Desktop bounds even when the previous
shutdown occurred in Mini Player. Invalid Desktop
bounds and prompt-triggering expanded Mini sizes are never restoration targets.
When no valid Desktop record exists, Navis begins from the useful 1200×760
Desktop candidate and clamps it to the selected display's visible work area
(which already excludes system chrome); on a smaller work area this uses the
available area while retaining the 800×600 Desktop View minimum whenever the
area permits it. Diagnostics expose only the state-record version, restoration
source (`saved`, `fallback`, or `clamped`), and persistence completion—not file
paths or monitor identifiers.
Normal native close is intercepted until the controller has saved playback
(`savePlayback`, at most two seconds) and finished writing the current state
record, then released through `window_manager`; a resize
immediately followed by close must therefore retain the latest valid Desktop
bounds rather than relying on an unawaited callback.
On macOS, closing the window hides it instead (Apple Music and Spotify
behaviour): `onWindowClose` persists the same state record, then calls
`WindowManagerAdapter.hide()`, while `setPreventClose(true)` stays on and
`_isClosing` is never set, so every later close hides again, in Mini Player as
well. A full-screen window leaves full screen first (`setFullScreen(false)`,
then `onWindowLeaveFullScreen`, bounded at 3 s), so no empty Space remains and
full-screen bounds are not persisted, unless the exit wait times out (3 s) or
fails, in which case Navis persists and hides anyway. A failing `hide()` is logged. Playback
and the audio handler keep running. Cmd+Q and Dock > Quit still terminate.
`AppDelegate` returns `false` from `applicationShouldTerminateAfterLastWindowClosed`
(AppKit also applies it to a merely hidden window, so `true` would quit on every
close-button hide) while `MainFlutterWindow.close()`, reached only by a real
close, terminates the app so a close that `setPreventClose` does not catch
leaves no windowless process. `applicationShouldHandleReopen` shows,
un-minimizes and focuses the main window whenever that window is not visible,
even if another panel is open. The gate is
`_hidesOnClose` (tests set it with the `hideOnClose` constructor argument), true
only for the real `window_manager` adapter on macOS; Linux and Windows still persist, release the close
prevention, then close.

On Linux the runner ends the process with `_exit(0)` when the window is destroyed
(`linux/runner/my_application.cc`): tearing the engine down while libmpv runs
crashes. Nothing after `destroy` runs, so state that must survive a close is saved
before it. SIGTERM (logout) closes the window and takes the same path. The database is not closed; WAL
keeps every committed write. The restart after a self-update leaves with Dart's
`exit(0)` instead.

On Windows the runner ends the process with `TerminateProcess` when the window is
destroyed (`windows/runner/flutter_window.cpp`), for the same reason; an ordinary
`ExitProcess` is too late as well. As on Linux, nothing after the window's
destruction runs, so state is saved before the close and the database is not
closed. Logging off or shutting down sends no close, so nothing extra is saved
there. The restart after a self-update leaves with Dart's `exit(0)` instead.

On macOS `AppDelegate.applicationShouldTerminate` ends the process with `_exit(0)`
once Flutter answers `.terminateNow`, for the same reason. Flutter first cancels
the quit and asks Dart, which saves the playback state in `onExitRequested` before
it agrees. A second quit during that save ends the app at once: Flutter's own
delegate stops asking after the first.

The Dock menu (`AppDelegate.applicationDockMenu`) lists the current track as a
disabled "Title — Artist" item when something is loaded, then Play or Pause,
Next and Previous. `MacosDockMenuBridge`
(`lib/src/features/player/data/macos_dock_menu_bridge.dart`, started by
`macosDockMenuProvider` from the app shell, macOS only) uses the
`com.navis.app/dock_menu` method channel created in `MainFlutterWindow.swift`.
Dart calls `update` with `{hasItem, title, artist, playing, playPauseLabel,
nextLabel, previousLabel}` whenever the shown state changes (identical states
are dropped; labels are localized in Dart from the existing `nowPlaying*`
strings) and Swift keeps only the last one and shows the stock Dock menu until the first
`update` arrives. Swift calls `command` with
`{action: playPause | next | previous}`; the bridge runs it through
`desktopPlayPause`, `desktopNextTrack` and `desktopPreviousTrack`
(`desktop_transport_actions.dart`), the same functions the desktop keyboard
commands use, so radio mode behaves identically: Next leaves the station and
Previous does nothing. Disposing the bridge pushes an empty state.
The same `update` also feeds a menu-bar "Controls" menu (Play or Pause, Next,
Previous) that `AppDelegate.installControlsMenu` adds to `NSApp.mainMenu` before the
Window menu, once, after launch. The payload carries a `controlsMenuLabel`;
until the first `update` the menu reads "Controls" with its items disabled, and
items are disabled whenever `hasItem` is false. Choosing an item sends the same
`command` call, so it works with the window hidden. It is native rather than
Flutter `PlatformMenuBar` because that replaces the whole menu bar and would
drop the stock Edit menu. It has no key equivalents: the in-window transport keys
(bare Space and arrows, Option+punctuation) would steal keys from text fields.
The isolated Desktop-layout diagnostics deliberately shuts down from Mini
Player and verifies the following launch starts in Desktop View at the last
validated Desktop bounds.
Mini window controls float as compact transparent icon buttons at the top-right edge,
away from the metadata pane. They disappear whenever Queue, Lyrics, or another
embedded panel is active, so those surfaces retain unobstructed controls. The
controls fade quickly instead of popping when panel visibility changes, and
their hover feedback highlights only the icon glyph. The
compact Queue sheet remains mounted for its reverse slide/fade when closed, so
button, Back, and swipe dismissal match its entrance rather than popping away.
The
default 720×405 entry uses the richer Mini Player composition; the tight layout
is reserved for smaller usable viewports. Always-on-top is shown only when the
current platform can honour the request. Linux Wayland disables the control
because normal-window stacking is compositor-owned; its stored preference is
retained for a future supported session rather than presenting a non-functional
pin.
Legacy Focus Player bounds/settings are imported once. `screen_retriever`
work areas select the display with greatest window intersection and keep the
title bar visible after display or DPI changes.

Clone-only authenticated diagnostics expose `GET /v1/presentation/window`
for mode, bounds, work area, availability, always-on-top, and pending-transition
state. `POST /v1/presentation/window` drives deterministic logical resizing,
mode selection, and transition resolution for the Linux runtime gate.

### Queue and Info side panel

One widget, `_SidePanel` (`app_shell_side_panel.dart`), serves the desktop and
the touch wide layouts: a header with Queue and Info tabs and a close button,
over the tab body (`QueueSheet` in embedded mode, or `NowPlayingInfoSidePanel`,
the Now Playing info grid). The tab (`desktop_side_panel_tab`) is persisted and
shared; whether it is open (`desktop_side_panel_open`) is persisted for the
desktop only. Both are written through `AppSettingsDao.updateDesktopSidePanel`.
The desktop style (`desktop_side_panel_style`, `docked` default or `floating`,
Settings › Desktop › Queue and Info Panel, `updateDesktopSidePanelStyle`) only
decides whether the panel may dock; `desktopSidePanelDocks` in
`desktop_layout.dart` is the one gate.

- **Desktop, Docked style, window >= 1200 px (`kSidePanelDockWidth`).** The panel is docked:
  360 px (`kDesktopSidePanelWidth`) at the end edge of the workspace, between
  the top and the player bar, beside the page (the D0 columns reflow to the
  narrower page, nothing overlays it). It is not a route: toggling only writes
  the setting, so there is no overlay, back or Esc handling and a page tap
  leaves it open. Both bar buttons and Ctrl/Cmd+J toggle it: the tab on screen
  closes, the other tab switches. The Info button opens the Info tab (the
  Track Info popover is one click deeper, the grid's Quality cell). Resizing
  across 1200 hides or restores it without a flash; a queue route open while
  the window grows past 1200 hands over to the docked panel.
- **Desktop, window < 1200 px, or the Floating style at any width.** The queue
  is the queue route: a scrim (tap closes) and the same `_SidePanel` at the
  end edge, Back and Esc close it. Reduced motion fades it in 120 ms with no
  travel. Floating never docks: the persisted tab is shared, but `open` is
  neither read nor written, so a relaunch shows no panel. Switching Docked to
  Floating while docked hides the panel and keeps `open`; switching back
  restores it. The post-frame guard re-reads the style, so a flip between
  build and callback never docks the route. Mini Player mode and the touch
  400 px panel ignore the style.
- **Touch (`touchSidePanelFits`: width >= 1200, height < 0.95 x width).** The
  Now Playing layer shrinks to the remaining width (`Positioned.directional`,
  never remounted) and a 400 px (`kTouchSidePanelWidth`) panel takes the end
  edge, full height; the tab is shared, the open state is not persisted.
  Other tablet sizes keep the floating queue panel or the phone sheet.

### Desktop Command System

`DesktopCommands` (`lib/src/routing/desktop_commands.dart`) centralises keyboard shortcut
handling. Commands are guarded before dispatch:

- **Text input guard** — transport and history shortcuts are suppressed when focus is
  inside any `EditableText` descendant, so they do not interfere with text editing
- **Focused-control guard** — bare Space and arrow shortcuts (no Ctrl/Cmd/Alt/Shift) are
  skipped while a leaf control (button, switch, slider, list tile) has focus or focus is
  inside a dialog, sheet or menu, so the control receives the key; the shell's own
  focus node and focus scopes do not count as controls; Space activates a focused control (Flutter's default
  `ActivateIntent`), and the desktop queue returns focus to its toggle only when the
  keyboard opened it
- **Mini Player guard** — page shortcuts are ignored while Mini Player is shown

Defaults: Ctrl/Cmd+F quick search, Ctrl/Cmd+K go to Search and focus its field,
Ctrl/Cmd+1–4 tabs (Ctrl/Cmd+2 cycles sections only on the Library root; on
macOS Settings is Cmd+, instead of Cmd+4, the platform convention),
Ctrl/Cmd+J queue, Alt+Left/Right (Cmd+[ / Cmd+] on macOS) history, and Escape
"Close overlay". Escape's persisted action name is still `toggleNowPlaying` for
saved-binding compatibility. Quick search changes its filter with Tab, or with
the arrow keys only while its field is empty.

Configurable bindings persist per action; a saved map that predates an action
keeps that action's default. Playback speed up/down/reset (`speedUp`,
`speedDown`, `speedReset`) default to the primary modifier with unshifted `.`,
`,` and `0`, because Shift changes the logical key of punctuation on many
layouts. On macOS speed-down is Cmd+`-` because Cmd+`,` opens Settings. Ctrl/Cmd+R
refreshes the library, its playlist list included; Ctrl/Cmd+Shift+R
(`forceRescanLibrary`, a full resync) asks for confirmation first, with the
Settings Repair Library wording. The desktop Library › Playlists header also has
a Refresh button, which fetches the playlist list as the touch pull does.

Bindings load from secure storage asynchronously. A change made before the load
finishes is kept and merged over the saved map, which is then written back. On
Linux without a keyring the storage read and write fail and bindings last only
for the session (known limit).

## Database file location

Linux, Windows, macOS and iOS store `navis.sqlite.sqlite` in the application
support directory; Android uses application documents. (iOS moved because the
Files app shows the whole `Documents` folder; see **iOS downloads in the Files
app** below.) `database_location.dart`
resolves both through path_provider, preserving clone diagnostics overrides.
Before opening off Android, a missing support database is migrated from
documents along with any `-wal`, `-shm` and `-journal` files; desktop and iOS
share one code path and the same safety properties.
The sidecars move first and the main file last, so the main file at the target
marks a finished move; a kill midway leaves the main file in documents and the
next launch resumes, counting a sidecar already at the target (its legacy
source gone, or an identical byte copy whose original was not yet deleted) as
moved. A cross-device move copies to `<name>.navis-part`, checks the size and
renames the part file into place, so a final name never holds a partial copy;
stale `*.navis-part` files in both directories are deleted at every launch.
After a copy-fallback move the legacy originals are deleted sidecars first and
the main file last. Rollback renames files back and copies (via a part file)
only across volumes.
A target main file with sidecars still in documents and no legacy main file
(a kill under the earlier main-first order, which iOS test builds may also have
hit; Navis never shipped on iOS) never attaches them, since the WAL may predate
later changes to the target: they are renamed `*.orphaned`.
Failure restores transferred files and falls back to documents; a rollback
failure preserves the remaining copy and fails opening rather than choosing an
incomplete database. An existing support database wins and leaves legacy files
untouched. No schema changes are involved.

## Newer database (downgrade guard)

A library whose `user_version` is above `NavisDatabase.currentSchemaVersion`
(`isNewerSchema`; 100000 and up is damage, not a version) is refused and left
unchanged, because Drift would run `onUpgrade` for it and write
the version down. Until its first successful open, `_ReopeningExecutor` reads the
version before the damage marker and before Drift, but not while proven damage
already blocks it: a repair may be renaming the file (`readSchemaVersion`, shared
with `schemaUpgradePending`; a present `-wal` is not checkpointed, only its
`-shm` index is rebuilt). A newer file throws `DatabaseNewerException`, which is
neither a SQLite error nor a `StateError`: no lock retry, damage check, repair or
reset applies, and audio bootstrap schedules no retry. A missing or unreadable
version opens as before; should a busy file turn out to be newer, `onUpgrade`
throws the same exception. A newer file still in the documents location is not
moved (that check reads the main file only, so a version still in a `-wal` moves
with the whole set and is refused afterwards). `NavisDatabase.newerFile` makes
`NavisApp` show `DatabaseNewerScreen`, which offers no action. Versions before
this guard cannot refuse.

## Damaged database recovery

SQLite code 11 (malformed) or 26 (not a database) is the only verdict that can
send a person to repair, and only after a file check agrees. `isDatabaseCorruption`
classifies an error; `checkDatabaseFile` (`database_damage.dart`) runs
`PRAGMA integrity_check(1)` on a raw connection in an isolate and answers
`damaged`, `clean` or `unknown` (busy, missing, unreadable, iOS before first
unlock: never damage). `_ReopeningExecutor` retries a corrupt open once, then
checks; a drift interceptor reports corruption from any statement, inside
transactions too, with one deduplicated check and a ten minute cooldown after
`clean` or `unknown`. A `damaged` verdict writes `<db>.damage`, closes the
delegate and blocks the executor with `DatabaseDamagedException`;
`NavisDatabase.damage` exposes it. A later launch re-verifies a marker once and
drops it when the file is clean. The Android background worker defers while a
marker exists.

While damage is set, background paths stand down quietly (no notice, one
info log per damage record, `databaseStandsDown` / `isDatabaseDamageError` in
`database_damage.dart`): the library sync coordinator defers with plan reason
`databaseDamaged` and the sync controller skips its startup, periodic and
persisted-state reads; `DownloadService` starts no work and errors from its
queue streams are ignored; the startup queue restore keeps the saved queue and
reports `deferred_damage`. Each resumes when the damage clears (repair or a
clean re-verify). The executor itself never swallows damage: it is what opens
the repair page.

While the database is blocked, `NavisApp` shows `DatabaseRepairScreen` before it
watches any setting (default Navis theme, system locale). Repair
(`DatabaseRepairController`) runs, in this order: `reverifyDamage()` (a `clean`
file returns to the app with nothing destroyed; an inconclusive check offers a
retry and destroys nothing), sign-out that keeps data, `repairDamagedFile()`,
then a session refresh. The repair sets the old file and its sidecars aside as
`<db>.corrupt[.N]` (forward-only and resumable: `.readopt` is written first, N
is claimed by an exclusive create and recorded in `.damage`), opens a fresh
schema on the same instance and only then drops `.damage`. A failure leaves the
marker and the page offers Repair again. Repair Library whose reset hits
corruption confirms damage and hands over to the same page instead of reporting
`cacheResetFailed`. While `<db>.readopt` exists the artwork prune is
off; after the next complete catalog sync the default download folder
is re-adopted (`DownloadService.readoptAfterRepair`) and files that match no
song are kept as "Not on your server" rows. No schema change is involved.

## External integration policy

External HTTP clients use a shared ASCII User-Agent containing the current
Navis version, `https://navis.porthorion.com` and `support@porthorion.com`,
including radio metadata, AutoEQ, cover-art fetching and update requests.

External browser links use `launchExternalHttpUrl`, which accepts only hosted
HTTP(S) addresses. MusicBrainz release-group links require a UUID identifier.

Navis talks to its own Subsonic server and, optionally, to external services:
Deezer, Last.fm, ListenBrainz, LRCLIB, the update feed, AutoEQ, radio station
streams and artwork the server links to. The user decides which, per service
and per feature. Everything is on by default, and a master "Online services"
switch means "Navis only talks to your server" when off. See
[the decision record](decisions/2026-10-04-external-integrations-policy.md).

ListenBrainz credentials are deleted on every server sign-out, with the
connection reset even if deletion fails. Teardown logs failures and continues.
Disconnect in Integrations instead retains the connection when deletion fails
and shows a retry notice.

The provider-held LRCLIB client shares a Retry-After cooldown across exact
lookups, search and downloads. HTTP 429/503 pauses requests until the supplied
seconds or HTTP-date (60 seconds without valid guidance). Lyrics use cached
or server alternatives without warning spam; backfill stops the current pass
after a rate limit and retries on the next queue pump. Subsonic shares the
HTTP Retry-After parser.

LRCLIB's `instrumental` result is a successful lookup. Schema 105 adds a
non-null, default-false `instrumental` column to `external_lyrics_cache` in its
own 104 → 105 migration. Both search and exact lookups retain the marker;
equally matching search records with real lyrics take precedence. The shared
lyrics resolver decides instrumental status after parsing synced lyrics, so
malformed LRC without usable plain lyrics still records a successful instrumental
result. It persists the marker without failure metadata, preserving any existing
plain lyrics and their source while refusing to mark rows with synced lyrics.
It exposes the status to every lyrics surface, and suppresses further
external requests regardless of cache age or a forced synced upgrade. The
existing empty-state layout displays the localized “Instrumental” status.
Server/embedded lyrics still win when later available; caching real lyrics
clears the marker when it adds lyrics to an empty instrumental row or supplies
synced lyrics. Refreshing an already marked plain-only row preserves its marker
so subsequent forced backfill cannot reopen the synced upgrade. Instrumental
rows use the existing cache reset lifecycle.
Backfill skips marked tracks even for **Backfill Now**, and its automatic
remaining-work check excludes them. Ordinary unknown-track misses retain the
seven-day backoff; rate-limited responses never mark a track instrumental.

Last.fm similar-track results are cached in `IntegrationJsonCache` under
`lastfm.similar-tracks`, keyed by normalized artist and track (case and
whitespace). The client is the shared layer for Same Vibes and Instant Radio.
Last.fm has no `track.getsimilar` data for most songs released since about
2015, and answers "Track not found" (code 6) for some qualified titles, so
`getSimilarTracksResult` tries three steps and caches the final result: the
title as given, the title without qualifiers (`stripTitleQualifiers`), then the
top three tracks of each of the five most similar artists (`artist.getSimilar`
plus the existing `getArtistTopTracks`), interleaved one track per artist.
`LastFmTrackFetchResult.source` tells the two origins apart in the Same Vibes
diagnostics. Results with tracks are kept 24 hours; an empty result is kept ten
minutes; request errors are not cached. Each entry records its request limit,
so a larger request refreshes an undersized entry and smaller reads return only
the requested number of tracks.
Cache I/O uses the existing asynchronous read and atomic-write path.

ListenBrainz connection validation and listen submissions distinguish explicit token
rejection (`valid: false`, HTTP 401/403), integration policy blocking, rate
limiting (HTTP 429 and `X-RateLimit` budgets), and service unavailability
(documented-endpoint HTTP 404/410/5xx, non-JSON/HTML responses, malformed
validation responses and transport failures). Settings and onboarding share
localized reason-specific copy, including the HTTP status when available.
An unavailable response never clears credentials or changes token validity;
the existing scrobble retry queue retains listens without an age limit
(see "Integrations and scrobbling" in `docs/features/integrations.md`). Requests keep the documented
[`/1/validate-token` and `/1/submit-listens` paths](https://listenbrainz.readthedocs.io/en/latest/users/api/core.html)
and explicitly follow up to five same-origin redirects, preserving authorization,
method and POST data on 307/308; cross-origin and HTTPS downgrade redirects
are refused without forwarding credentials. No response body or token enters
these exceptions or connect-flow logs.

ListenBrainz listen submissions observe `X-RateLimit-Remaining: 0` and
`X-RateLimit-Reset-In`, holding subsequent dispatches for the stated seconds
(up to five minutes). Malformed headers are ignored. Client and dispatcher
retain the deadline; deferred events stay queued without retry penalties,
and Subsonic delivery continues independently.

- **Model** (`features/integrations/domain/integration_feature.dart`):
  `IntegrationService` (key, host, display name, verification requirement),
  `IntegrationFeature` (stable `<service>.<feature>` key such as
  `deezer.topSongs`, mapped to its service) and `IntegrationPolicy`, a pure
  value object with `==`/`hashCode`. The policy answers
  `allows(feature) = master && !disabled(service) && !disabled(feature) &&
  verified(service)`, `isUserToggleable(feature)` and `lockReason(feature)`
  (`masterOff`, `serviceOff`, `notVerified`, in that precedence).
- **Verification.** Last.fm is verified by `hasLastFmApiKeyProvider` (a stored
  key validated on save, or the local-development define); ListenBrainz by
  `listenBrainzTokenValid`, which the existing 401/403 handling clears. Every
  other service needs no credential. `isEnabled(feature)` is `allows` without the
  credential check, for flows that validate the credential themselves, such as
  weekly playlists revalidating a stored ListenBrainz token.
- **Storage** (`app_settings`, schema 91): `external_integrations_enabled`
  (master), `disabled_integrations` (JSON list of disabled service and feature
  keys) and `integrations_notice_dismissed`. Three features keep the column that
  already stored their switch, so no data moved and every reader and diagnostics
  script keeps working: `useLrclib` (`lrclib.lyrics`), `updateCheckEnabled`
  (`updates.automatic`) and `listenBrainzScrobblingEnabled`
  (`listenbrainz.scrobbling`). `legacyInstantMixEnabled` is no feature's switch
  any more: it is the Instant Mix mode column (`true` is Server Mix), and the
  Same Vibes source is the reserved JSON entry `sameVibes.source.lastfm`
  and similar songs after a Search tap are switched off by the reserved entry
  `sameVibes.fromSearch.off` (absent means on; see
  `docs/features/integrations.md`). Only features without a column live in
  the JSON set, and a column-backed key found there is ignored. The migration also turns
  `listenbrainz.feedback` off for an install with a valid token and scrobbling
  off, which keeps the old coupling of feedback to the scrobbling switch; from
  then on feedback follows only its own policy switches.
- **Writers.** The three new columns are deliberately absent from the full-row
  `AppSettingsDao.saveSettings`, so a stale screen snapshot cannot overwrite
  them. They are written only by `updateIntegrationPolicy`, `setExternalIntegrationsEnabled`,
  `updateIntegrationsNoticeDismissed` and `setIntegrationEnabled(key, enabled:)`,
  the single path for any feature or service toggle: it writes the legacy column
  for a column-backed feature and otherwise read-modify-writes the JSON set in a
  transaction. The other integration-owned columns (`useLrclib`,
  `updateCheckEnabled`, `legacyInstantMixEnabled`, the Last.fm key and the
  ListenBrainz connection) are written by `AppSettingsDao.saveSettings` only
  when given, and `SettingsRepository.saveSettings` never gives them: they
  change through `setIntegrationEnabled`, `updateLastFmApiKey` (the key
  alone) and `updateListenBrainzConnection`, so a stale screen snapshot cannot
  revert a switch, a key or a token clear. No settings page resets them: the
  Playback page's Reset Defaults is scoped to `resetPlaybackDefaults`.
- **Provider.** `integrationPolicyProvider` selects only scalar settings and the
  raw JSON string, so unrelated settings saves do not rebuild it, and it is
  **fail-closed**: while settings load or have failed it is
  `IntegrationPolicy.denyAll()`. Code that must not trust a possibly loading
  provider (queue actions, `startPreferredMix`) builds the policy from freshly
  read settings with `integrationPolicyFromSettings`. The Instant Mix mode is
  decided by the pure `resolvePreferredMixMode` (Same Vibes through Deezer or
  Last.fm, or Server Mix); `preferredMixModeProvider` and
  `preferredMixModeFromSettings` are its only entry points.
- **Update checks.** `updateProvider` reads the manual "Check now" request before
  deciding. Only the master and `updates` service switches block a manual check;
  `updates.automatic` blocks only the automatic one. The request is a plain
  field on `UpdateForceCheckNotifier`, not provider state, because the provider
  consumes it while building.
  A failed manual check shows an error notice and a "check failed" tile subtitle in About.
- **Weekly playlists.** `listenBrainzDiscoverStreamProvider` watches
  `isEnabled(listenbrainz.weeklyPlaylists)`. When the gate closes it clears the
  session cache and last-visible list, so Made for You and Library › Playlists
  lose the virtual playlists at once. The check is repeated after every wait
  (the stored token, the caches, the startup idle delay), and its requests carry
  a `CancelToken` cancelled when the provider rebuilds, so turning the switch
  off while the token is read sends no token validation. Artist Top Songs
  likewise re-reads `lastfm.topSongs` after its Last.fm cache read and passes
  its `CancelToken` to `artist.getTopTracks`; the guard interceptor checks only
  the service, so feature switches rely on these call-site rechecks.
- **Enforcement, in two layers.** *Call-site gates* make a section hide itself
  instead of failing: Same Vibes (`lastfm.sameVibes`), the radio fill
  (`deezer.radio`, then `lastfm.radio`), artist Top Songs (`deezer.topSongs` or `lastfm.topSongs`,
  via `artistTopSongsAllowedProvider`; with neither, the section and the "This
  Is" card are hidden), scrobbling and feedback (their credential readers return
  no token), lyrics (`useLrclibProvider` is `allows(lrclib.lyrics)`; the
  download service takes a `readLyricsAllowed` callback instead of reading the
  column), the update tile and provider, the AutoEQ dialog (search still uses
  the bundled catalogue; refresh and download are disabled) and the weekly
  playlists stream. Gates use `allows(feature)`, which includes the credential
  check, except weekly playlists (`isEnabled`, see above). *The guard
  interceptor* is defense in depth. `createExternalDio(service, ...)`
  (`features/integrations/data/external_dio.dart`) builds the `Dio` of every
  external client (Deezer, Last.fm, ListenBrainz, LRCLIB, the update repository
  and service, AutoEQ, and the radio `RadioMetadataService` inside
  `NavisAudioHandler`) from `externalDioFactoryProvider`.
  `IntegrationGuardInterceptor` rejects a request, before it leaves the device,
  when the master switch or that service's switch is off. It checks the service
  level only; whether a feature is on is the call site's decision. A call the
  user started (key or token validation, "Check now", the update download and
  AutoEQ refresh/download) sets `options.extra['navis.userInitiated']` (see
  `userInitiatedOptions`) and bypasses the service switch, never the master
  switch. `ListenBrainzApiClient.validateTokenDetails` sets it only when its
  caller passes `userInitiated: true` (Integrations and onboarding), so the
  weekly stream's automatic revalidation obeys the service switch. The policy is
  read per request, so clients that already exist obey later changes.
  `NavisAudioHandler` receives `readRadioPlaybackAllowed`, checked before any
  transport or queue changes: the master switch permits external streams, and
  the configured server host remains allowed when it is off. Host matching is
  case-insensitive. A missing callback preserves standalone handler compatibility.
  It also receives `readRadioMetadataAllowed`, which
  `RadioMetadataService` checks before every Azuracast poll and which stops the
  polling while it is false (ICY metadata, carried by the stream
  itself, is unaffected). Policy changes refresh the current station immediately:
  disabling replaces the API song and artwork with available ICY metadata, or
  clears the song metadata so the station name is displayed and the source is
  `none`. Missing ICY artist/artwork fields clear the previous API values.
  Re-enabling restarts polling
  unless the candidate API already failed its initial probe. Re-enabling an
  unconfirmed candidate starts a fresh two-failure probe budget. Restarting the
  station retries detection for a rejected candidate. The audio handler
  lives outside Riverpod, so it also takes a `createRadioMetadataDio` factory.
  Two failed initial polls (HTTP, timeout, malformed JSON or missing
  `now_playing.song`) abandon the candidate
  API for that station and immediately apply the latest ICY title. A station
  with a successful API response keeps polling through transient failures.
  Requests from an earlier station/listening generation cannot publish metadata.
  Switching stations stops metadata listeners before replacing the station or
  awaiting its source load; a current failed source load also stops them.
  Superseded radio failures cannot clear station state or report failure. Radio
  source-load failures use the same terminal recovery as stream failures:
  stop the player, restore the saved queue paused, and emit one global notice.
  `RadioPlaybackUnavailableException` reports that handled startup failure to
  callers; radio cards leave its notice to the shell, and diagnostics returns
  HTTP 502 with `station unavailable` rather than an internal error. Radio
  card callbacks use the queue selection epoch to discard stale errors; a
  successful retry dismisses its earlier radio error notice by notice identity.
  Policy-driven artwork refreshes retain the current song title and artist in
  the system media item. Rebinding the same station to a replacement player preserves the source
  of its displayed metadata until a fresh update arrives.
  Playback diagnostics report the active radio station, stream host only, last
  applied metadata source, displayed title/artist and artwork hosts plus opaque
  URL hashes for displayed and published media-item artwork for that station only.
  Artwork URLs, credentials, paths, queries and fragments are never emitted.
  The diagnostics station comes from current handler state rather than the last
  broadcast snapshot, and its
  published artwork is null while the new station loads;
  see the field contract in [development-workflow.md](development/development-workflow.md).
- **Server-linked images.** `ExternalArtworkImage`
  (`common_widgets/external_artwork_image.dart`) replaces the call sites that
  loaded arbitrary URLs with `CachedNetworkImage` or `Image.network`. It checks
  `integrationAllowsArtworkUri` and then loads through
  `coverArtCacheManagerProvider`; a refused URL shows the caller's own
  placeholder. `integrationFeatureForArtworkUri`
  (`features/integrations/domain/integration_artwork.dart`) is the single
  host-to-feature mapping: the hosts of both server addresses
  (`serverHostsProvider`) always load; `dzcdn.net` and `deezer.com` map to `deezer.artistImages`; `last.fm`,
  `lastfm*` and `audioscrobbler.com` to `artwork.serverLinked`;
  `listenbrainz.org` and `coverartarchive.org` to
  `listenbrainz.weeklyPlaylists`; any other host to `artwork.serverLinked`.
  Radio art cannot be told by host, so its callers pass `radio.nowPlaying`
  explicitly. `CoverArtHttpFileService` repeats the check at service level
  (`allowUri`: master and service switches only) so code paths that bypass the
  widget are covered, which means radio art also needs the artwork service on.
  When station art is refused or fails to load, the fullscreen radio art viewer
  shows the same radio placeholder as Now Playing instead of a blank area.
  A load that belongs to a feature (radio art) also carries
  `coverArtFeatureHeader` (`coverArtFeatureHeaders(feature.key)`, set by
  `ExternalArtworkImage` and the two URL-style consumers); the service consumes
  it, never sends it, and asks `allowFeatureUri`
  (`integrationAllowsArtworkFeatureKey`: master, service and that feature's
  switch) at the same points as `allowUri`, so a radio download queued before
  `radio.nowPlaying` was switched off is refused instead of dispatched.
  The service checks again once a download slot is granted (a queued cover may
  wait while the policy changes) and follows redirects itself, checking every
  hop before its request is sent and forwarding caller headers only to the
  original origin; a refused hop releases the slot. The OS media session
  receives a radio art URL only while `integrationAllowsRadioArtworkUri`
  allows it: the user's own server always qualifies (Online services off means
  "only your server"), external hosts need radio metadata and the host's
  service. `NavisAudioHandler.updateRadioMetadata` publishes the original
  http(s) URL in `MediaItem.artUri` when allowed and no art when refused (the
  station placeholder shows), so AudioService, which fetches whatever it is
  given with its own unguarded cache, never sees a refused URL. Every policy
  change re-runs `updateRadioMetadata()`, which clears refused art on the next
  update. Only hosted http(s) URLs are published (a hostless `file:` URL never
  counts as the user's server). On Android `AndroidSystemArt` passes the
  http(s) URL through and drops any `file:` URI, which Android Auto cannot open.
  The art AudioService downloads itself uses a dedicated cache manager
  (`systemArtworkCacheKey`, `createSystemArtworkFileService` in
  `navis_audio_handler_bootstrap.dart`) whose file service asks
  `integrationAllowsRadioArtworkUri` after the slot wait, on every redirect hop
  and before dispatch, so an allowed URL cannot redirect to a refused host.
  Feature-tagged loads use their own cache key (`coverArtFeatureCacheKey`), so
  the cache manager never merges them with untagged downloads of the same URL
  (it keeps the first requester's headers).
  It calls `onMissingCover` only for the server's own host (`isServerUri`), so an
  external 404 never asks the server to refresh a cover id. The two URL-style
  consumers (`now_playing_screen.dart`'s radio art provider and
  `dynamic_accent_provider.dart`) apply the same check. Artist header URL
  selection and prewarm checks are pure. External image lifecycle and fetch
  boundaries report refusals to `ArtworkCallRecorder`; allowed requests are
  counted only by the HTTP transport.
- **Observability.** `IntegrationCallRecorder`
  (`integrationCallRecorderProvider`) is an in-memory ring buffer (200 calls,
  100 spans) fed by the guard interceptor, the shared `ArtworkCallRecorder`
  image boundary, and `recorder.span(name, counts, duration)`. All external
  image HTTP hops (including redirects) are recorded under the `artwork`
  service, regardless of which service/feature permits the image. The
  `CoverArtHttpFileService` records status and elapsed time through response
  body consumption, with transport, HTTP and invalid-image failures as `error`.
  Signature validation accepts JPEG, PNG, GIF, WebP, BMP, ICO, TIFF and
  AVIF/HEIC/HEIF image brands so system art retains those server formats.
  Image lifecycle and fetch-time refusals record `blocked` through the same
  boundary; build methods and repeated system permission checks are pure.
  Refusals are deduplicated by service, host and redacted path in a bounded
  200-destination LRU, cleared when the integration policy changes. Repeated
  refusals refresh their LRU position without changing counters or call history;
  an evicted destination can record again. Own-server hosts and cache hits
  add no requests. The main cover-art cache, AudioService's dedicated art cache,
  Windows SMTC's guarded loader and `PlaybackArtCache` all use this transport;
  `PlaybackArtCache` retains its durable/offline files and atomic writes.
  Servers can reuse a cover id, so `clearCoverArtCachesProvider` (sign-out,
  library cache reset, Clear Cache) empties both cover caches, deletes the
  `navis_art_*` temporary files, then clears Flutter's image cache; a playback
  art fetch still running stores nothing. The
  integration recorder stores service, method, path (no host, query or headers),
  status, duration and `ok`/`error`/`serviceError`/`blocked`, plus per-service
  counters. User identifiers after `/user/` or `/users/` are replaced with `*` before path
  truncation, recording and info logging. The Top Songs pipeline records its
  source fetch, local match and server match as
  spans. Source fetches that throw record `failed: 1` with zero result counts;
  completed fetches record `failed: 0`, including empty results.
- **Settings › Integrations**
  (`features/integrations/presentation/integrations_settings_screen.dart`,
  listed under Connection) is where these switches change after setup; the
  onboarding Integrations step (below) writes the master and service switches
  once, on Finish. It shows the master switch, then the services in four
  groups with a Settings-hub-style group heading (Discovery: Deezer, Last.fm;
  Listening history: ListenBrainz; Now Playing: LRCLIB, Internet radio,
  Artwork; App: Updates, AutoEQ; a group with no applicable service is omitted).
  Each service is a section: a
  `NavisSectionHeader` carrying the service switch, one line saying what is
  sent to which host, the credential (the Last.fm key field in keyless builds,
  "Key included with this build" otherwise; the ListenBrainz token field) and a
  `SwitchListTile` per feature. Every switch writes at once through
  `SettingsRepository.setIntegrationEnabled` /
  `setExternalIntegrationsEnabled`. A locked switch is disabled and its
  subtitle gives `lockReason`; master- or service-locked switches show the
  stored choice that returns when unlocked, unverified ones read as off.
  Token validation records its result with the targeted
  `updateListenBrainzConnection`, not a full-row save, and turns scrobbling on
  only for a new connection; it then refreshes the weekly playlists through
  `refreshWeeklyPlaylistsAfterTokenValidationProvider` (composition root), so
  the Integrations feature never imports Home. A saved Last.fm key is written
  with `updateLastFmApiKey`. A locked service switch's semantics label carries
  its lock reason. The Updates section is hidden where About hides
  update controls (web, and iOS except the sideload build); `updateProvider` also returns null there
  (`updateUiAvailable`), so no non-sideload iOS path contacts the update host. Playback and About hold no copies of these
  switches; About keeps "Check now", disabled while the master or `updates`
  service switch is off. Its service names, the line about what each service
  sends and the lock reasons come from `integration_copy.dart`, shared with
  onboarding.
- **Onboarding Integrations step** (step 4 of `OnboardingScreen`). The master
  switch, then one switch per service (Deezer, Last.fm, ListenBrainz, LRCLIB,
  and Updates, except on web and on iOS outside the sideload build) with the same one-line description, and
  "Fine-tune per feature in Settings › Integrations". The choices live in the
  onboarding draft (`externalIntegrationsEnabled`, `disabledIntegrations`) and
  are written only when changed on Finish, through
  `setExternalIntegrationsEnabled` and `setIntegrationEnabled` (service keys
  only; feature switches are untouched); Finish then writes
  `updateIntegrationsNoticeDismissed(dismissed: true)`. Skip writes nothing, so
  the defaults (all on) stay and the 1.5.0 notice stays pending. Last.fm is
  locked with its reason until a key is verified (validated in the draft, or
  supplied by the local-development define); the key field is hidden only
  when that define supplies one. The ListenBrainz
  switch is not locked by a missing token: switched on, it shows the token
  field, whose validation (`userInitiated: true`) stores the token at once as
  before. Both fields hide while the master switch or their own service
  switch is off. When setup runs
  again with Online services stored off, the guard (which reads stored
  settings, not the draft) would refuse any check, so Validate is disabled and
  the fields say to finish setup with them on and connect in Settings ›
  Integrations. Every step is built under a `Builder` below the preview
  `Theme`, so step text follows the look chosen in the first step.
- **Diagnostics.** Clone-only `GET/POST /v1/presentation/integrations` reports
  and changes the policy; read-only `GET /v1/diagnostics/integrations` returns
  the recorder's counters, calls and spans in every mode. See
  `docs/development/development-workflow.md`.

Deezer, Last.fm, ListenBrainz, LRCLIB and Subsonic share
`AppConstants.userAgent`, derived from the newest changelog version. A client
header regression test checks it against `pubspec.yaml` so release versions
cannot silently drift. Last.fm key unmasking accepts hexadecimal digits only;
signed or whitespace-prefixed pairs are rejected.

### Deezer and artist Top Songs

Deezer's public API (`api.deezer.com`) needs no key. `DeezerApiClient`
(`lib/src/api/deezer_api_client.dart`) is built by `deezerApiClientProvider`
through `externalDioFactoryProvider`, so the guard and the call recorder apply,
with 8-second timeouts. One `RequestLimiter` per client keeps every Deezer
feature together under 5 requests per second and 4 in flight, at most 2 of the 5
for background requests. Deezer documents a quota of about 50 requests per 5
seconds, but answered code 4 while Navis started at most 32 per 5 seconds from
one IP, and at 5 per second still for 17 of the 106 requests of a fresh first
launch (Home's warm-up with an artist page opened during it). The real budget is
lower than documented and may be shared with the user's server, which also calls
Deezer (a server with a Deezer remote source searches it for every `search3`),
so Navis cannot know it. Waiting requests start in order, except that foreground
ones (the artist page and the other pages the user opens) always go before
`background` ones (Home's New Releases, its artist resolution and the Trending
chart); background requests start whenever no foreground one waits and their own
rate allows. Cancelled waiters fail promptly, even during a pause, and consume
neither the total nor the background start budget, including cancellation after
a slot is granted but before the request callback runs. Deezer reports errors as
HTTP 200 with `{"error": {"type", "message", "code"}}`: code 4 (quota) pauses
the shared limiter for 5 seconds initially, doubling consecutive quota pause
episodes up to 80 seconds. Concurrent answers from requests already in flight
share one episode. A successful answer (including code 800) resets the backoff
only if its request started at or after the latest pause ended. The pause is set
before releasing the request slot, so every Deezer request waits it out, and the
request that hit it is retried after the pause: up to 3 times for a foreground
request, once for a background one; code 800 ("no data") reads as an empty
result, and any other code throws `DeezerApiException`. Endpoints used so far:
`/search/artist`, `/artist/{id}/top`, `/search/track`, `/artist/{id}`,
`/artist/{id}/related`, `/artist/{id}/albums` and `/chart/0/tracks`; new ones go
through `getJson` to inherit the limiter and error handling. The models
(`DeezerArtist`, `DeezerAlbum`, `DeezerTrack` in
`api/models/deezer_models.dart`) are hand-written, like the ListenBrainz ones,
and round-trip through `toJson` for the cache. In some regions
`/artist/{id}/top` returns no tracks for every artist, so callers must have a
fallback.

- **Cache.** `IntegrationJsonCache`
  (`features/integrations/data/integration_json_cache.dart`,
  `integrationJsonCacheProvider`) keeps one JSON file per entry under
  `<application support>/integration_cache/<namespace>/`, with the key and
  its own expiry inside, written by rename. Clone diagnostics stay isolated
  because the directory comes from `path_provider`, which clones replace.
  `DeezerCache` holds the Deezer namespaces and lifetimes: artist name to id
  30 days ("not on Deezer" 7), artist details and related artists 7 days,
  an artist's albums and track searches 24 hours, charts 6
  hours. It replaced
  `LastFmArtistCache`; files that cache wrote (`lastfm_top_<hash>.json`) are
  no longer read. On the first cache operation, an asynchronous sweep deletes
  only root files matching `^lastfm_top_[0-9a-f]{16}\.json$`; directories,
  symlinks, nested files and other names are untouched. The initialization
  future is shared across concurrent operations; a failed root lookup is
  cleared so the next operation retries. The sweep runs once per cache instance
  (once per launch for the app-owned cache); an entry that cannot be deleted
  does not prevent cleaning up the others. Existence checks during cache
  operations are asynchronous.
- **Artist resolution.** `DeezerArtistResolver`
  (`deezerArtistResolverProvider`) uses the id of a library artist
  `ext-deezer-artist-<id>` directly. Otherwise it reads the cached mapping or
  runs `/search/artist` and keeps only artists whose `normalizeMetadata` name
  equals the library name. Between such namesakes, the one whose Deezer
  albums share the most normalized titles with the library artist's albums
  wins (up to three are compared, one request each); equal overlap goes to the
  most fans. Only when no name is equal, artists whose names
  `artistNamesMatchLoosely` become candidates: one side may carry a leading
  article the other lacks (The, A, An, Los, Las, Le, La, Les, Die, Der; two
  different articles never match, and "The The" keeps its article), "&" reads
  as "and", and spacing and punctuation are ignored. A loose candidate, even a
  single one, is taken only when its Deezer albums share at least one title
  with the library artist's (most shared, then most fans); without library
  album titles no loose match is accepted, so another artist's photo, top
  songs and Missing Albums are never bound to a page on a name alone. So "The
  Black Eyed Peas" (with "Elephunk") resolves to Deezer's "Black Eyed Peas".
  The loose comparison is for resolution only, never for display. Mappings
  are cached by server account (`integrationAccountScopeProvider`, a hash of
  the server URL and username), library artist id and normalized name, so two
  library namesakes or two accounts never share one. They carry a version; a
  "not on Deezer" cached before loose matching existed is asked again. Only a
  decision whose every lookup answered is cached: when an album lookup fails
  (a quota error, a timeout; a cancellation still propagates), the comparison
  stops, nothing is cached, and that call answers without the album evidence
  (no loose match; the namesake with the most fans), so the next visit asks
  again instead of hiding the artist's Deezer sections for a week.
- **Top songs sources** (`ArtistTopTrackSources`,
  `features/library/data/artist_top_track_sources.dart`): Deezer
  (`deezer.topSongs`) first, then Last.fm (`lastfm.topSongs`), then none, up to
  50 songs. Deezer takes `/artist/{id}/top?limit=50`; whenever that gives fewer
  than 50 (none in some regions, a handful for niche artists: one for Masayoshi
  Soken when measured), `/search/track?q=<name>&limit=100` fills the list.
  Search tracks are kept only when their `artist.id` is the resolved id (results
  include covers and remixes by others), one per
  `normalizeMetadataKeepingEdition` title and never an edition already listed
  (so "Wonder" and "Wonder (Japanese Version)" both stay while a remaster folds
  in), most popular first. If the search fill fails, successful top tracks
  remain available and the partial response is not cached; cancellation still
  stops the load. Deezer failing or knowing nothing hands the whole list to
  Last.fm; fewer than 10 Deezer songs get Last.fm's songs not already listed
  appended, without listener counts. Each source caches its answer for 24 hours
  (the Deezer entry keeps the top and search parts; an entry written before the
  search fill reads as a miss). The result is a list of neutral
  `ArtistTopTrackSeed`s (`features/library/domain/artist_top_track.dart`: rank,
  title, artist, source, Deezer popularity, Last.fm listeners, album, length,
  Deezer track id). Only Last.fm seeds carry listeners, so only they show a
  number.
- **Providers** (`artist_top_tracks_provider.dart`, keyed by
  `(artistId, name)`): `artistTopTrackSeedsProvider` loads up to 50 seeds and
  stays alive 5 minutes after its last listener. The artist page's
  `ArtistTopTracksSection` watches `artistTopTracksProvider`, a
  `StreamProvider` over the first 10 seeds only; the "This Is" card watches
  the same provider, so the artist page never resolves 50. Only the "This Is"
  page (`artistTopTracksPlaylistProvider`) resolves all of them. The clone-only
  `artistTopTracksPresentationFixture` replaces the seeds.
- **Matching** (`ArtistTopTrackResolver`): remembered matches and Deezer
  tracks the library holds as `ext-deezer-song-<id>` are read in one DAO
  query; then the local pass (`getTrackMatchCandidates` and
  `pickBestTrackMatch`; a source's album and length only add confidence and
  never reject a song that title and artist alone accept);
  the local pass yields to the event queue every 4 open seeds to keep Home
  scrolling responsive while resolving artist top songs and Trending;
  then `search3` for what is left, by 4 workers pulling from one queue (no
  batch barrier) with the provider's `CancelToken`, cancelled when the
  provider is disposed. Like the ListenBrainz weekly matcher, a copy on the
  server is preferred over an equally good remote result, and server copies
  the library does not hold yet are stored as provisional rows
  (`persistProvisionalSearchSongs` in `provisional_search_songs.dart`, shared
  with the weekly playlists), so the next local pass finds them. The stream
  emits after the local pass when it found songs and searches follow, and
  once at the end, so rows move at most twice and an empty first result never
  hides the section or flips the card; rows still searched in that first
  emission carry `ResolvedArtistTopTrack.isMatching`. Callers can also ask for
  that emission when nothing is found yet (`yieldPendingRows`), for progress
  batches (`progressEvery`) and for remembered unmatched songs to be searched
  again (`researchUnmatched`); Trending uses them. A search running or
  finished in this session is shared by the section and the page.
- **Remembered matches** (`ArtistTopTrackMatchStore`, namespace
  `top-songs.matches`, one file per server account and library artist; a
  store can use another namespace and keep entries longer, as Trending's
  does): seed key (edition title
  and artist) to song id or unmatched, with when it was checked; remote matches
  keep the whole song. Entries are trusted for 24 hours. Remembered library
  songs must still exist (checked by the same DAO query), and remembered remote
  and unmatched songs go through the local pass again on every visit, so a
  synced copy replaces them; they skip `search3` until they are a day old.
  A store that keeps entries longer than a day (Trending's) searches an
  older remote match again only for a copy on the server: it is never
  replaced by another remote result or lost to a failed search. A remote
  song the library holds as a row (provisional and external: one that was
  played or whose song menu opened, or an `ext-deezer-song-<id>` row) is
  treated the same way: it plays at once, but never counts as a library
  match, so the library pass and the daily upgrade-only check still run
  (the DAO's candidates leave provisional rows out).
  `artistTopTrackMatchSyncBridgeProvider` (watched by the app shell) clears the
  namespace and the session's searches after every library sync that
  succeeded fully or partly, mirroring the ListenBrainz weekly matcher, then
  refreshes the library-relative integration results
  (`refreshIntegrationLibraryResultsProvider`: the resolver, artist pages'
  Deezer ids, top songs and New Releases; Trending refreshes itself), so an
  empty Home result
  does not outlive the sync that fills the library. `clear()` and the
  store's disposal on an account change advance its generation; a resolution
  passes the generation it started under to `save`, so results computed
  before the sync or for the previous account are dropped instead of written
  back. Server-data reset on sign-out (and the library cache reset) also
  deletes the remembered matches (Trending's too) and the Deezer artist
  mappings (`clearIntegrationLibraryCacheProvider`).
- **No source.** With neither source allowed (Online services off, or both
  top-songs switches off), or when none of the first ten songs is in the
  library, the artist page shows neither the section nor the "This Is" card;
  the page's own Shuffle button covers shuffling the artist. The top-songs
  page route keeps a plain empty state ("No Top Tracks") without an action.

### Remote artist and album pages

An artist or album page whose entity the library does not hold yet (a
remote `ext-…` id from search, Fans Also Like, Missing Albums or New
Releases, or a library id not synced yet), or a remote artist without albums
or a remote album without tracks, is fetched before it shows; the page never
reads "Not Found".
- Opening runs the existing hydration through the sync controller:
  `hydrateOpenedArtist` / `hydrateOpenedAlbum`
  (`LibrarySyncController`), the same `getArtist` / `getAlbum` target syncs
  as `registerArtistInteraction` / `registerAlbumInteraction`, returning the
  result (null when none was needed or no server is signed in). Concurrent
  opens of an artist share one request. Rows land as provisional external
  rows, as before. A remote album marked hydrated without a stored track
  is fetched again (`LibraryDao.countSongsByAlbum`). Artist and album
  hydrations rely on Drift announcing their nested DAO writes once, after the
  outer commit, so a WAL reader never re-reads old rows. The
  pages also re-read their artist or album stream when it still misses a row
  the request stored.
- A remote `ext-…` song cannot be liked (owner decision, 1.5.2): the server
  resolves such an id to the library song it duplicates, so a like would star
  that song while the app kept a separate local like. Every heart and menu
  item shows disabled for one and a tap shows `remoteSourceActionUnavailable`;
  `StarSyncDao.toggleSongStarred` refuses it (no local star, no API call), the
  safety net for the media-session like. A queue entry relinked to its library
  id is an ordinary library song. A dimmed remote heart exposes disabled
  semantics ("Like unavailable for remote songs", `RemoteLikeSemantics`) yet
  stays tappable for the notice. Downloads map a remote copy to its library
  song first (`DownloadService._libraryIdsFor`: relink, then alias; a failed
  mapping falls back to the given ids). The annotation dispatcher never sends
  an annotation for a remote song id (`StarSyncDao.nextDue` skips it). Each
  starred sync relinks the unsent remote likes first
  (`_moveRemoteLikesToLibrary`, best effort, through the serialized
  `relinkExternalCopiesProvider`) and then drops what remains locally
  (`StarSyncDao.dropRemoteSongLikes`, nothing sent). `remapSongIdentity` of a
  remote id moves its like only while the star was never sent and the library
  song has no pending unlike, and drops the copy's queue rows instead of
  moving them; a like the server already received is left to the starred
  snapshot. If the relink fails, unsent likes stay for the next sync. A failed
  or held download is
  logged with its reason and a path-free detail, and long-press (right-click
  on desktop) copies "<reason>: <detail>".
- An `ext-…` id is remote whatever its row's flag says. Until the page has
  its minimum (artist: the stored artist with albums the request stored,
  even before the page's album list has read them, or a successful
  hydration that stored none; album: the stored album and, for a remote
  album, at least one track: a remote album without one never shows as an
  empty album), it shows `DetailLoadingView`
  (`features/library/presentation/detail_load_states.dart`) inside the
  page's own scaffold: an app bar with a back button
  (`NavService.back`, the Library when there is no history) and Refresh,
  the artwork and name the library or the route already has, "Loading
  Remote Artist…" / "Loading Remote Album…" ("Loading Artist…" / "Loading
  Album…" for a library id) beside a small spinner, the Remote mark, and a
  still outline of the albums or tracks to come. Everything else (photo,
  biography, Deezer sections, top songs) fills in through its usual
  providers once the page shows.
- When the request ends the page settles only on real data: the entity is stored
  (a remote album songs-hydrated, a remote artist with albums), or a remote
  artist has none and the hydration succeeded (`detailHydrationConfirmed`; no
  request, a partial or a skipped one confirms nothing). Loading is bounded:
  after `kDetailHydrationTimeout` (20 seconds, for example while the request
  waits behind a running library sync) the page shows the failure state, and a
  late answer still fills it. The controller remembers a successful hydration
  that found an artist without albums for the server session
  (`artistConfirmedWithoutAlbums`, cleared with the per-session hydration set),
  so a reopen that needs no request still shows the artist as empty. Anything
  else, including a request or library read that throws, a failed, cancelled or
  network-deferred request (`detailHydrationFailed`), or an artist, album or
  album-list stream that cannot be read, ends in `DetailLoadFailedView`: "Could
  Not Load This Artist/Album", Retry (which also re-reads a failed stream), and
  "Search for <name>" (artists filter, or albums with "title artist") when a
  name is known.
- The name comes from the stored row, else from the route: `NavService`
  `openArtistDetail(…, name:)` and `openAlbumDetail(…, name:, artistName:)`
  add `?name=` and `&artist=` (`AppRoutes.detailNameParam` /
  `detailArtistParam`). Every link to an artist or album that may not be
  stored passes them: search results, song menus (library, album, playlist,
  search), album artist links, the artist and album menus, Fans Also Like, Missing Albums and New Releases. Library lists and
  Now Playing links open stored entities only.
- A page showing its entity carries `detailPageShownKey`, which the
  diagnostics release-card control reads.
- Refresh (`DetailRefreshButton`, on every artist and album page) and Retry
  re-run the hydration (`refreshArtist`, `requestTarget(album)`). A page
  that already shows its entity keeps it and reports a failed refresh with a
  notice.

### Artist page layout and discography sort

The page order is header, action bar, filter field (touch only), Top Tracks
with the "This Is" card (side by side from a 1200 px desktop pane, else the card
under the tracks), Albums, Featured In, Missing Albums, then the biography
beside Fans Also Like or Similar Artists (from an 840 px pane; stacked below
that, and the related artists alone without a biography). Widths are the pane's
(`LayoutBuilder`), not the window's. The Albums header carries a sort menu
(Newest (Year), Name, Recently Added) shown with two or more albums.
`artistAlbumSortProvider` holds the choice for the session (not persisted) and
`artistAlbumSectionsProvider` passes it to `watchArtistAlbumBuckets(sort:)`,
whose comparator orders Albums and Featured In by the same key; the default is
the old year-first order and `watchAlbumsByArtist` is unchanged. Once the hero
has scrolled under the app bar (a `ValueNotifier` flipped by the page's scroll
controller, not per-pixel rebuilds) the app bar shows the name, with a small
portrait, Play and Like from a 600 px pane.

### Deezer on the artist page

Three more artist-page features use Deezer, each behind its own switch and each
hiding itself or falling back when the switch is off, Deezer has nothing or a
request fails. The providers are in
`features/library/presentation/artist_deezer_providers.dart`, keyed by
`ArtistPageKey` `(artistId, name)`. They share `artistDeezerIdProvider` (the
resolver above), which is only watched after a feature switch has been checked,
so with all three off the page sends nothing to Deezer. `DeezerCatalog`
(`features/integrations/data/deezer_catalog.dart`, `deezerCatalogProvider`)
reads `/artist/{id}`, `/artist/{id}/related`, and `/artist/{id}/albums` through
the disk cache: artist details and related artists 7 days, albums 24 hours, "not
on Deezer" included; errors are not cached. The resolver shares one resolution
between callers asking for the same library artist and name at once (Top Songs
and these sections on a first visit).

- **Header photo and fans** (`deezer.artistImages`,
  `artistDeezerDetailsProvider`). `artistHeaderImageUrls`
  (`features/library/domain/artist_header_image.dart`) lists the server's
  photo (large, else medium), then Deezer's `picture_xl`. Empty strings, URLs
  that do not parse, Last.fm's grey star (`isLastFmPlaceholderUrl`, hash
  `2a96cbd8b46e442fc41c2b86b821562f`) and Deezer's picture without a hash are
  left out, and the integration policy filters the rest. The header tries
  them in order: a photo that fails to load hands over to the next after the
  frame, and the plain name header is the last step, never a blank box.
  Failures of photos no longer offered are forgotten, and pull-to-refresh
  gives the header a fresh state, so failed photos are tried again. While
  the server's artist info loads, the name header stands in. The summary line
  under the name is "12 albums • 4.1M fans" (`artistDetailFanCount`, compact
  format). Its album count, and the "Biography · N albums" title, is
  `artistPageAlbumCount`: the larger of the artist row's count and the
  page's listed albums, so the remote albums that opening the page stores
  (an Octo-Fiesta artist list counts only local ones) update it as they
  arrive. The "This Is" card uses the same first photo.
- **Fans Also Like** (`deezer.similarArtists`, `artistFansAlsoLikeProvider`).
  Deezer's related artists are matched to the library by `normalizeMetadata`
  name through `libraryArtistNameIndexProvider` (`LibraryArtistNameIndexCache`
  in `features/library/data/library_artist_name_index.dart`): one index of every
  library artist, keyed in a background isolate for more than 64 artists, kept
  until the artists table changes (drift `tableUpdates`, so a sync or a remote
  artist written by search marks it stale) and rebuilt on the next lookup, so a
  sync's many artist batches cost one rebuild and an artist page costs one map
  lookup per related artist. Between library namesakes a server artist beats a
  remote one, then more albums. `fansAlsoLikeEntries` puts library artists
  first, each group in Deezer's order, and drops the page artist.
  `SimilarArtistsSection`
  (`features/library/presentation/similar_artists_section.dart`) draws it in the
  same two-row grid as the server's Similar Artists, which it replaces when it
  has artists: library artists keep their art and open their page; others show
  the Deezer photo with the Remote mark and open the server's remote artist
  `ext-deezer-artist-<id>` (`SimilarArtistEntry.deezerArtistId`) on a remote
  artist page (see *Remote artist and album pages*), which offers a search for
  the name when the server cannot provide it. The server's Similar Artists show
  as soon as Deezer has nothing or fails, or when Deezer has not answered within
  2.5 seconds (`kFansAlsoLikeServerFallbackDelay`); whichever list shows first
  stays, so a late Deezer answer never swaps it.
- **Missing Albums** (`deezer.missingAlbums`, `artistMissingAlbumsProvider`).
  Hidden, without asking Deezer, while the library albums load, when the artist
  is remote or when any of its albums, own or Featured In, is remote: the
  server's remote catalogue (Octo-Fiesta) always wins. Otherwise
  `missingDeezerAlbums` (`features/library/domain/missing_albums.dart`) keeps
  record types `album` and `ep` (singles belong to Home's new releases,
  compilations are left out), drops a Deezer album that a library album (own or
  featured) holds as `ext-deezer-album-<id>` or under the same
  `normalizeMetadataKeepingEdition` title, so remaster and deluxe packaging
  match while "(Japanese Version)" stays its own album, and lists them newest
  first, one per edition. A `ContentShelf` of `ExternalAlbumCard`s
  (`common_widgets/`, the `AlbumCard` look and `AlbumCardLabel`, with a
  policy-checked cover URL) follows the album grids, subtitled "2021 • EP".
  Cards take `ContentLayout.shelfCardExtent`, the size Home's album carousels
  also use (smaller under Home's compact density). A card opens the server's
  remote album `ext-deezer-album-<id>` (`remoteDeezerAlbumId`) with its title
  and artist as route names, on a remote album page that plays like any album
  and offers a search when the server cannot provide it. The card takes the
  feature it belongs to, so Home's new releases reuse it; its "2021 • EP" label
  and cover come from
  `features/integrations/presentation/deezer_release_labels.dart`. (The release
  sheet with a "Search your server" button that cards opened before was retired
  in favour of these pages; the user expects a missing album to open and play
  like any album.)

### Deezer on Home

**Section order.** `HomeSectionIds.resolveOrder` and `resolveHidden`
(`features/home/domain/home_section_ids.dart`) turn the saved order and hidden
list into what Home shows; Home, the onboarding artwork warmup and the
Appearance reorder list all use them. A default section a saved order lacks,
such as one added in a later version, goes right after its nearest default
predecessor that is present; unknown and repeated ids are dropped. A saved
hidden list decides every section the user has seen; a section hidden by
default that is in neither saved list (added after 1.4.2) stays hidden.

**Home shelves.** The designed default order is Jump Back In, Quick Picks,
You Might Like, New Releases, Made for You, Random Albums, Recently Liked
Albums, Liked Songs, Your Artists, Browse by Genre, By Decade, Radio, Recently
Added, Most Played, Recently Played, On This Day, then the hidden-by-default
Recently Played Tracks and Frequent Albums. The ids `jump_back_in`,
`quick_picks`, `your_artists`, `browse_by_genre`, `made_for_you`, `by_decade`,
`radio` and `on_this_day` are new in 2.0 and are not hidden by default;
upgraders get each one next to its default neighbour.
- **Page gate.** `HomeSectionIds.requiredPage` names the Library page a section
  needs (Your Artists: Artists, Browse by Genre: Genres, Radio: Radio). While that page is
  off, Home skips the section and its gap and persists nothing; the settings row
  is greyed with a Turn On button, and turning the page back on restores the
  section where it was.
- **De-dup.** Jump Back In and Recently Played read one list
  (`homePlayedAlbumsProvider`). `homeJumpBackInAlbumProvider` decides the card's
  album (null while hidden), and Recently Played, the wide pair and Quick Picks
  (`homeQuickPicksProvider`, keyed by that album id) each exclude exactly that
  id; with the card hidden they get the first album back. Quick Picks shows only
  unfiltered: Liked and Downloaded hide it. Under the Downloaded filter a failed
  downloaded-ids load is an error with Retry, not a shimmer.
- **Look.** Every section title is one style (`titleLarge`); list rows keep
  duration and a More button on touch; Quick Picks tiles are 164 x 56 with
  flush art and titles on up to two lines. A word never breaks across lines:
  tiles widen until the built-in titles (Liked Songs, Downloaded) fit at the
  text size, a longer word elsewhere scales the title to 85% at most and then
  ellipsizes on one line, and Track Info's shortcut rows give the label its
  longest word before the value (`textMinIntrinsicWidth`); Genre and Radio tiles share `homeTileGradient` (six dark hues,
  white text, any theme); the By Decade row scrolls the selected chip into
  view.
- **Quick Picks** (`homeQuickPicksProvider`): Liked Songs, Downloaded (only
  while `showDownloadedPageProvider` is on; it opens the Downloaded Library
  page, and switching the page off just hides the tile), up to three own
  playlists, then recently played albums, at most 8 tiles. It stays loading until
  every source of a page that is on has a value, errors if one failed, and hides
  under 4 tiles.
- **Jump Back In** is a dismissable welcome-back card. It shows only when its
  section is on, nothing is playing, and now minus the last activity is at
  least `kJumpBackInReturnGap` (1 h); the last activity is the newer of the
  newest play (`HistoryDao.watchLastPlayedAt`) and the in-memory dismissal
  (`homeJumpBackInDismissedAtProvider`, forgotten on a cold start). The gap is
  re-checked when the app resumes (an `AppLifecycleListener` in the provider)
  and when any input changes, with no timer. The card offers the newest played
  album under the Home filters that is not the album loaded in the player
  (`homeLoadedAlbumIdProvider`: the handler's current song once its queue is
  loaded, else the saved queue's current entry; hidden while that is loading,
  so a restored queue never flashes its own album); none left hides the card.
  Play history is written when a track starts, so starting playback hides the
  card until the next gap. The close button and a swipe both dismiss it.
- **Wide pair.** On wide touch panes and desktop, when Jump Back In and Recently
  Played both show and the card shows and Recently Played still has albums after the de-dup,
  `_buildHome` draws one row at Jump Back In's slot: Recently Played (the next
  three albums with the day each was played) beside the Jump Back In card
  (24 px apart on desktop and touch), and skips Recently Played's own slot. The decision is made once before the section
  loop; phones and any other case keep the two separate sections.
- **Made for You** is `playlistLibraryItemsProvider` filtered to its Made for
  You section (ListenBrainz weekly mixes, Trending), shown by `HomeMixShelf` as
  wide 1.6:1 `HomeMixCard`s (`home_mix_card.dart`) that open the same pages as
  the Library rows. The cover is a strip of up to `kMixCoverMaxSlices` distinct
  song covers (`PlaylistCoverMosaic` with `maxSlices`, never ListenBrainz's
  square image) under an accent-tinted scrim, with the title and credit at the
  bottom-start and a round Play button at the bottom-end while any song is
  playable; Play queues the mix through `queueVirtualMix`. Card width is
  `ContentLayout.mixCardWidth` (section width less 84, at most 340, on phones so
  the next card peeks; 296 from 600). Under Flat text over artwork the texts sit
  below the art like an album card's. Any filter hides it.
- **By Decade** reads `LibraryDao.watchAlbumDecades` (known years from 1900,
  oldest first) and `watchAlbumsInDecade` (most played first, 20). The chip
  defaults to the decade with the most albums (a tie goes to the newest) and
  resets when its decade leaves the list; it is not persisted. Under Downloaded
  the providers filter by the downloaded album ids and shimmer while they load.
- **Radio** merges `radioStationsProvider` (server, kept through a failed
  reload) and `localRadioStationsProvider`, server first and de-duplicated by
  id, at most 20; both filters hide it and it needs the Radio page. A server
  error with no station shows Retry.
- **On This Day** is `HistoryDao.watchSongsPlayedAround` centred on one year
  ago (three days either side, edges included) with the date before the artist,
  so a long artist name never cuts it. The provider returns every distinct song
  of the window; `homeOnThisDayPicks` applies Liked/Downloaded first and keeps
  five. It is computed when the provider builds, so it does not tick.

**Random Albums** (section id `random_album_list`, hidden by default, after
New Releases; a saved hidden list that predates it leaves it hidden).
A plain carousel of 20 albums: `homeRandomAlbumListProvider` is its own
`getAlbumList2(random)` draw, separate from `homeRandomAlbumsProvider` (You Might
Like falls back to that one), and `homeDownloadedRandomAlbumsProvider` is a
one-shot `getAllAlbums()` snapshot for Downloaded only, so albums-table writes do
not reshuffle it. Both re-pick when a library sync finishes (succeeded or
partial, never mid-sync) and on Home pull-to-refresh; the legacy id
`random_albums` is You Might Like.

**New Releases** (`deezer.newReleases`, section id `new_releases`, right under
You Might Like in the default order; a saved order that lacks it gets it
there, one that already places it is left alone). `homeNewReleasesProvider`
(`features/home/presentation/home_deezer_providers.dart`):
- Candidates are up to 30 library artists from `LibraryDao.getTopPlayedArtists`:
  by the summed play count of their songs, liked artists first among equal
  counts; artists without plays count only when liked. When fewer than 30
  qualify (a new account with little play history),
  `LibraryDao.getArtistsByLibraryWeight` fills the rest, ranked after them:
  most liked albums, then most songs, then most albums, leaving out remote
  artists, artists without songs or liked albums, "[Unknown Artist]" and
  "Various Artists". With the switch off, no signed-in account or no
  candidates it returns nothing without asking Deezer. It watches the
  account scope, so signing out empties it and another account recomputes it.
- It then waits for `homeDeezerIdleProvider`: no library sync running, then 3
  seconds (`homeDeezerStartupDelayProvider`), then again no sync running (one
  may have started meanwhile), once per session.
- Three workers read each artist's Deezer id through the resolver (artists it
  cannot identify are skipped) and its first five releases
  (`DeezerCatalog.recentArtistAlbums`, `/artist/{id}/albums?limit=5`, cached 24
  hours apart from the full list), all as background requests: the Deezer
  limiter starts any waiting artist-page request first, so Home's warm-up
  yields to the page you open. An artist whose request fails is skipped;
  the provider lives for the session, and invalidating it (pull to refresh)
  or switching the feature off cancels the requests. The
  `home.newReleases` span counts artists, resolved, failed, releases and those
  in the library.
- `selectNewReleases` (`features/home/domain/new_releases.dart`) keeps releases
  from the last 30 calendar days (today included, announced future dates
  excluded), newest first with the higher-ranked artist first on a tie, one
  per Deezer album and one per edition title of an artist (Deezer lists clean
  and explicit releases apart), at most 12. `libraryAlbumIdForRelease` links a
  release to the library album stored as `ext-deezer-album-<id>` or with the
  same `normalizeMetadataKeepingEdition` title.
- The section hides itself while it first loads, fails or is empty, and under
  the downloaded-only and liked-only filters; a refresh keeps the shown cards.
  `HomeNewReleasesShelf` (`home_new_releases.dart`) is Home's album carousel of
  `ExternalAlbumCard`s: a one-line (scrolling) title and an artist line, like
  the other album carousels.
- A tap (`openHomeNewRelease`) opens the library album when linked; else the
  server's remote album `ext-deezer-album-<id>`, named by the release title
  and artist, on a remote album page (see *Remote artist and album pages*).
- The onboarding warmup returns no artwork for it, so onboarding never asks
  Deezer. Pull-to-refresh invalidates it.

**Trending Now** (`deezer.trending`). No shelf of its own: a virtual playlist
in Made for You and in Library › Playlists right under the weekly playlists. It
works like the weekly playlists. `homeTrendingProvider`
(`home_deezer_providers.dart`, a `StreamProvider`):
- Returns nothing without asking Deezer while the switch is off, no account
  is signed in or the library has no artists (it watches the account scope,
  like New Releases); otherwise waits for `homeDeezerIdleProvider` and reads
  `/chart/0/tracks?limit=100` (`DeezerCatalog.chartTracks`, cached 6 hours)
  as a background request. While `TrendingDetailScreen` is open
  (`trendingScreenOpenProvider`, set after the first frame, cleared on
  dispose) it skips the idle gate and reads the chart as a foreground
  request; a build already waiting at the gate restarts past it, one already
  past it is not restarted.
- Matches every chart song with the top-songs matcher on its own resolver
  and store (`trendingTrackResolverProvider`, `trendingMatchStoreProvider`:
  namespace `trending.matches`, key `deezer-chart`, per account, entries kept
  14 days): remembered matches and `ext-deezer-song-<id>` rows, the library
  pass, then `search3` for every song left, whoever the artist, with remote
  results allowed and server copies preferred and stored as provisional rows.
  Remembered remote and unmatched songs are searched again once a day; a
  remote match is then only upgraded to a server copy.
- Emits every chart row at once (`yieldPendingRows`), the unsearched ones
  `isMatching`, then the final rows; unmatched songs stay as rows, so the
  numbering has no gaps. Two searches run at once. A pull to refresh (or the
  page's Retry) calls `homeTrendingRefreshProvider.refresh(manual: true)`:
  six at a time, an update every six finished searches, and remembered
  unmatched songs searched again. That mode applies only to the run the
  request starts (`HomeTrendingRefreshNotifier.takeManual`); any later
  rebuild, such as a switch toggled, is automatic again. A refresh or
  turning the switch off cancels the searches.
- A library sync does not clear its store:
  `homeTrendingSyncRefreshBridgeProvider` re-runs it after a sync that succeeded
  fully or partly (unless a refresh started meanwhile, as Home's pull to refresh
  does), so the library pass picks up synced copies and only songs due for their
  daily check are searched. Sign-out and the library cache reset clear the
  store.
- Spans: `trending.localMatch`, `trending.serverMatch` and `home.trending`
  (`chart`, `playable`, `remote`, `manual`).
- `playlistLibraryItemsProvider` groups rows as Your playlists, Made for you,
  then Other playlists. Device and own server playlists sort together by name
  ignoring case; other server playlists sort the same way. The DAO also uses
  `Collate.noCase` for its playlist stream. Ownership reads the retained
  username through `playlistViewerProvider` (server config, not the API client),
  so it does not depend on an online API.
  `canEditPlaylist` accepts local rows; server rows must not have `readOnly`
  true, and their owner must match the username ignoring case. A missing owner stays
  editable; a known owner with an unknown username (server config not loaded)
  is not, so other users' playlists never show edit controls. Own rows
  additionally exclude comments starting with `Auto-imported from '`.
  Read-only smart playlists therefore fall under Other. Old Navidrome imports
  with edited comments and imports from servers without `readonly` cannot
  always be recognized; playlists created by the user in other clients remain
  their own. Each `PlaylistLibraryItem` exposes its section for the Library UI.
- `PlaylistActions` supplies create/rename/delete/add/remove/reorder methods.
  Device mutations use only `PlaylistDao`; server mutations retain their
  header sync invalidations and throw when the API is unavailable.
  Creation and rename reject blank trimmed names. Server creation disables
  transport retries because repeating it can create another playlist.
  Server edits of one playlist (add, remove, reorder) run one at a time in
  order (`_edits`) through one shared tail (`_serverEdit`): on success the
  resulting list is stored through `PlaylistDao.replacePlaylistSongs`; after
  success or failure it invalidates `playlistSyncProvider` and starts a
  `requireFresh` playlist hydration without awaiting it, so it cannot join one
  that began before the edit and a failed edit still reverts the optimistic
  UI state. Remove names the song, not a position: the detail screen captures
  the chosen row's id and its occurrence count when the menu opens, and
  `removeAt` re-reads the server list inside the chain and removes that
  occurrence with a single `songIndexToRemove`, then reads the list back and
  classifies it before any further write. Navidrome 0.64 counts hidden rows
  that `getPlaylist` omits (left by 1.5.1's multi-id adds; a ghost stays until
  an index removal hits it, and a visible delete only renumbers), so an index
  can miss. Expected list (plus rows another client added): done. Unchanged:
  the index hit a hidden row, so it is sent again (ten calls at most; this is
  also how the last song goes, since an empty replace is a no-op). One visible
  row above the chosen one gone: the repair rewrites the list without the
  chosen occurrence (`createPlaylist` with `playlistId`, as reorder does),
  which also drops the rows the server hides from `getPlaylist`. Anything else
  means another client edited meanwhile and throws `PlaylistChangedException`
  without writing. Accepted limits, both only on a playlist that already has a
  hidden row: a network failure between the index call and the repair can leave
  the wrong row deleted (once per hidden row), and a repair that has to go in
  steps (below) stops there. Subsonic has no compare-and-set, so another
  client's edit landing inside the index call on such a playlist can also go
  wrong. If it removes a row above the chosen one, the repair restores that row.
  If the read-back is unrecognised, the wrongly removed row stays deleted.
  Adds send one id per request, since a multi-id
  add on 0.64 adds nothing visible and leaves such a hidden row. The caller also passes how many copies the shown
  list held:
  none left removes nothing, and a different count throws
  `PlaylistChangedException` without writing, so a stale or repeated tap never
  removes a copy the user kept. A server can hide songs from `getPlaylist`
  that its `getPlaylists` header still counts (Navidrome: files marked
  missing), and a rewrite from the listed songs would delete them for good. So
  reorder, removal and the rewrite of a kept upload compare the header count
  with the listed count before writing; a higher one throws
  `PlaylistUnavailableSongsException`, and the screen asks before repeating the
  edit with `dropUnavailable`. No header row or count, or an equal one, edits as
  before. An agreed removal rewrites the list without the chosen song instead
  of removing by index, so the unlisted songs are gone and it is not asked
  again. Navidrome 0.65 and later (from the server's current `ping` answer, not
  the fingerprint saved at sign-in) counts removal indexes among listed songs
  only, so removals there do not ask unless the repair rewrite is needed; it
  then adds the wrongly removed song back (at the end) before asking. Reorder
  sends the list the screen showed; inside the chain it re-reads the playlist
  and, if that differs (an add or remove landed meanwhile), throws
  `PlaylistChangedException` without writing, so a stale list can never
  resurrect a removed song or drop an added one. Device playlists make the same
  check against the stored list in one transaction.
- Long playlists: `createPlaylist` and `replacePlaylistSongs` send the whole song
  list in one request. Proxies refuse long request lines (nginx and Apache by
  default above 8 KB, about 260 Navidrome songs), so a query above 1,800
  characters goes as a form-encoded POST when the server advertises OpenSubsonic
  `formPost` (`ServerCapabilities.supportsFormPost`); only the auth parameters stay
  in the URL, and a redirect is not followed because it would drop the body.
  Without the extension the single GET is tried first, since it works on a direct
  connection; a refused POST is also tried once as that GET. A 3xx or 4xx (not
  401 or 429, and also a 501 to the POST) without a Subsonic answer to such a long request becomes `SubsonicRequestTooLongException`, and `PlaylistActions`
  goes in steps (`_rewriteInSteps`), one song per request: add everything from the
  first difference on at the end, read back, then remove the old rows by index,
  last first. A proxy that answers a 5xx or nothing may leave the server to apply
  the write later. A failed add is therefore read back before it is sent again
  (three tries, no sooner than a Retry-After asks), and the final list is read and
  compared: rows of a song sent again after an unanswered try are taken out in
  one more pass, and rows this edit cannot have added end it with
  `PlaylistChangedException`. That pass writes only if the list is still the one
  the first pass left, or has gained just such songs at the end. An index
  removal applied twice would take the next song, so it is sent again only after
  a Subsonic error answer, a bare 404 or 405, or 429; otherwise the list is only
  read again, up to three times, and the edit fails if the row stays. An upload
  deletes the device copy only when the list read back holds nothing extra.
  A removal the server still holds when the next edit starts is not covered: if
  it lands during that edit, the rows below it shift.
  Every request reads the live client, since a network or address switch
  replaces it, and an edit stops
  when the account changed (`connectionIdentity`). The list never gets shorter than it was: a failure
  while adding takes the added rows out again, one while removing leaves songs
  twice, and both are reported. Steps need exact indexes, so they write nothing
  when the header counts unlisted songs. A song the server answers error 70 for is
  skipped if the playlist did not have it; a bare HTTP 404
  (`SubsonicEndpointNotFoundException`) may come from the proxy alone and counts as
  a failure. Save as
  Playlist creates the playlist with the first 20 songs and adds the rest; on
  failure it deletes the playlist again, unless the server answered the create
  with one it already had. An upload keeps the short server playlist and the
  device copy, and the next save completes it while the app keeps running (after a
  restart it creates a new playlist). A lost answer to the first 20 songs, also a
  proxy's 5xx, is resolved by looking for the new playlist. Whenever a playlist
  stays short, or that search fails, `PlaylistPartlySavedException` makes the notice
  "Saved on server: N of M songs", with N below M even when the server holds a
  song twice; playlist notices show also when the page the change was started
  from is gone.
- The phone song-actions sheet on the playlist detail screen
  (`_showSongActions`) is scrollable like `showSongContextMenu`:
  `isScrollControlled`, `useSafeArea`, a 0.85 x screen-height cap and a
  `SingleChildScrollView`. Without it the eight rows (song with artist and
  album) overflowed the 9/16 default cap and "Remove from playlist" fell
  outside the sheet on phones with a mini player.
- Device playlists use `local:<uuid>` IDs and `isLocal: true`. The DAO replaces
  their song occurrences in one transaction, preserving duplicates and order,
  skipping IDs absent from `songs`, and recomputing count, duration (missing
  durations count as zero), and the first retained song's cover. Empty lists
  clear the cover and have zero count and duration. Detail sync skips local
  rows; queue loading, downloads and Android Auto reuse the existing stored
  song paths without fetching a server playlist.
- `playlistCreateOnServerProvider` exposes the sticky create destination
  (default on), and its notifier's `setOnServer` persists explicit choices
  through a targeted settings writer. `playlistServerCreationAvailableProvider`
  supplies the dialog's enabled state. Offline or without an API, the effective
  choice is off and writes are ignored; the saved preference is retained.
  Server creation requires the existing reachability controller to report online,
  so a failed server probe disables it even on a connected network.
  Full settings saves cannot overwrite it.
- `showCreatePlaylistDialog` is the one create dialog, used by the Library
  Playlists FAB and the add-to-playlist sheet's "New playlist". Its "Save to
  server" `SwitchListTile` reads `playlistCreateOnServerProvider` and writes a
  tap through `setOnServer` straight away (a local `_tapped` value bridges the
  settings round trip); while `playlistServerCreationAvailableProvider` is
  false it is off and disabled with an offline subtitle, and nothing is saved.
  Creation goes through `PlaylistActions.create` and a failure shows
  `playlistsCreateFailed`. Device playlists sit in Your playlists with the
  subtitle "On this device · N songs" (`playlistDetailMeta` with
  `playlistsOnDevice`, also in the add sheet); the detail owner line reads "On
  this device"; deleting one uses `playlistsDeleteLocalConfirmMessage`. The
  queue's "Save as playlist" still creates a server playlist only.
- Library › Playlists shows each section under a `NavisSectionHeader` only when
  more than one section has rows (the retired `listenBrainzPlaylistDivider`).
  Touch layouts put a `ListFilterField` above the list;
  desktop layouts use the Library type-to-filter query. Both match the
  displayed title case-insensitively, including the localized Trending Now
  title, and a filtered-empty list offers the clear action. Desktop versus touch
  follows `resolveAdaptiveContextFor(...).useDesktopShell`, not the host OS.
  Long-press, the desktop ⋮ button and right-click open Edit Playlist/delete
  only when `canEditPlaylist` holds. Edit Playlist is the rename dialog plus,
  for device playlists only, a Save on Server switch (disabled with a note
  while `playlistServerCreationAvailableProvider` is false).
  `PlaylistActions.uploadToServer` shares one in-flight move per playlist and
  snapshots the name and ordered song ids. Before creating, it snapshots server
  playlist ids through `getPlaylists`. The shared `ServerCreateRecovery` also
  handles radio moves: after a bodyless success or uncertain transport failure,
  it resolves exactly one new id with the expected name that also passes the
  caller's check against what was sent: a playlist must hold only snapshot songs
  (fewer is a partial save; none only if the snapshot had none), list every song
  its header counts and not belong to another user (one `getPlaylist` cannot
  find or reads incompletely does not match); a station must have the sent
  stream URL. Existing same-name ids never count. An ambiguous result or failed
  lookup preserves the device copy and reports failure; retries in the same
  actions instance retain the original ids and snapshot and resolve again. A
  retry that finds no match creates again, since the earlier create may never
  have reached the server (one still running after a receive timeout can then
  leave a duplicate). A resolved playlist that `getPlaylist` reports as not
  found is forgotten, so the next save creates it again. A definite Subsonic
  error propagates without recovery. Recovery state is session-local;
  it does not survive replacement of the actions instance or app restart. An app
  kill after the server commits a create but before the local swap can therefore
  duplicate on retry; closing that ceiling requires persisting the pending create
  metadata (original server ids, snapshot and resolved id).
  The created playlist is read back with `getPlaylist` and validated before
  caching its actual ordered entries. `PlaylistDao.replaceLocalWithServer`
  compares the device name and ordered entries to the uploaded snapshot inside
  the replacement transaction. If changed, both copies remain and a notice says
  "Playlist changed while saving; the device copy was kept". The resolved server
  id remains pending for that device id. Saving again updates that same server
  playlist with the current device entries through
  `replacePlaylistSongs` (`createPlaylist` with `playlistId`: exact, duplicates
  and order kept on Navidrome 0.64.2, which ignores several removal indexes) and
  the name through a name-only `updatePlaylist`; an empty device list is cleared
  with single-index removals, last first, because an empty replace is a no-op.
  It then repeats the snapshot-checked replacement; recovery is
  completed only after the device row is replaced. After replacement, its old `local:<uuid>` id is recorded in
  `playlistMovedToServerProvider`, which an open `PlaylistDetailScreen` follows
  via `NavService.replacePlaylistDetail`. The result carries kept/total counts;
  partial acceptance shows "Saved on server: N of M songs". A readback failure
  retains the device copy and resolved id for retry. The post-upload header
  refresh uses the existing library target request path with `requireFresh`,
  queuing behind an older request instead of joining it. Sync execution retains
  the existing per-server lease. Before fetching headers, sync captures the
  existing local-mutation journal's increasing id; reconciliation preserves
  playlist headers and joins written after that boundary, including local
  uploads, and removes hydration work only for rows actually deleted. The
  journal records one latest write per playlist without a schema change.
  Journal-protected ids skip header upserts during stale reconciliation, so
  their cached headers can lag until the next sync.
  Other references (queue context, Android Auto browse ids, download queue
  `playlistId`) are looked up on demand or write-only and fall back to "not
  found". The upload is one-way. Rename, delete, add, remove and reorder all go
  through `PlaylistActions` and show `playlistsRenameFailed`,
  `playlistsDeleteFailed`, `addToPlaylistFailed`,
  `playlistDetailTrackRemoveFailed` or `playlistDetailReorderFailed` instead of
  swallowing the error. The playlist detail screen computes editability once per
  build and hides the drag handle and "Remove from playlist" when it is false.
  The handle (tooltip `commonReorder`) shows on desktop too, beside the hover
  actions; reorder row keys use the song id plus its occurrence number, not the
  index.
  The add-to-playlist sheet lists only editable playlists. `addSongs` skips
  ids the playlist already holds (read from the server just before the add, or
  the stored rows for a device playlist) and ids repeated in the picked list,
  and returns `(added, alreadyThere, failed)`; it makes no update call when
  nothing is new. The sheet reports a total failure (nothing added, some
  failed) as an error, a partial one as "skipped", and already-there songs as
  "Added N songs · M already in the playlist" or "Already in the playlist".
  Its notices use the opening context because the sheet is already closed when
  the result arrives.
- `playlistLibraryItemsProvider` adds a `PlaylistLibraryItem.trending` after
  the weekly playlists while the switch is allowed and an account is signed
  in, whatever the chart holds (rows are still loading, or there is no chart
  yet), so it can always be found. The virtual rows also stay listed, on
  their own, while the server playlists load or fail to load; a failure
  then shows as the usual error state (with Retry, which reads and syncs the
  server playlists again) as a row under them. Its id `virtual:trending:deezer`
  (`NavService.trendingPlaylistId`) makes `NavService.openPlaylistDetail`
  open the Trending page. The row shows the chart's covers and "N of M
  available • Deezer", like the weekly rows' "… • ListenBrainz".

**Hero albums.** The random album showcase prefers releases with at least three
songs (unknown counts qualify), preserving source order within the preferred
and shorter groups before taking up to twelve albums. Shorter releases fill
any remaining slots, including when every candidate is short. Server random,
liked discovery and local downloaded/liked/offline candidates reuse their
existing song counts without additional API requests.

**Hero items.** You Might Like shows library albums, plus the remote albums
Smart You Might Like resolves (`HomeRandomShowcaseAlbum`; `HomeRandomShowcaseItem` stays `sealed` with that one
subtype). Weekly ListenBrainz playlists and Trending Now live only in Made for
You, with no fallback into the hero when Made for You is hidden. Only albums show
Play in the hero.

**1.5.0 notice** (`IntegrationsNoticeCard`,
`features/integrations/presentation/integrations_notice_card.dart`). A
one-time row below the What's New row: "New in 1.5.0" and "Navis can now
use Deezer for top songs, artist photos and new releases. Review
integrations." `integrationsNoticeVisibleProvider` shows it once settings have
loaded, `integrations_notice_dismissed` is false and onboarding is complete
(`onboardingRequiredProvider == false`). It never waits for the
`ChangelogDiscoveryCard` above it to be closed: it tells people that Navis
contacts Deezer. Tapping it opens Settings ›
Integrations; tapping it or its close button writes
`updateIntegrationsNoticeDismissed(dismissed: true)`. Finishing onboarding (not skipping
it) also marks it seen, from the onboarding Integrations step. The notice and
the What's New row draw the same frame, `HomeNoticeCard`
(`common_widgets/home_notice_card.dart`), the shared notice tile: a
`surfaceContainerHigh` tile (Flat Surfaces: unfilled with a 1 px
`outlineVariant` border) with the Corner Style `lg` radius, a leading 40 px
`NoticeIconDisc` (or a custom `leading` such as a release cover), a
`titleSmall` w600 title, a two-line `bodySmall` subtitle, an optional compact
close button and optional actions (`NoticeAction`: a text secondary and a
tonal primary built from `NavisColorStyleData.tonalStyleOf`, never solid, per
the accent contract). Each caller keeps its own text and actions. The Home
update-ready element (`_UpdateTile` in `home_support_widgets.dart`, which
replaced the `MaterialBanner`) is the same tile: title "Navis {version} is
ready", a delivery-specific body, a "Release notes" text action, the tonal
Install / Download / Open in Play Store action, and a close button that
persists the dismissed tag and build through `UpdateCheckStore`. Only Home
hides that update; About still shows it, and a different tag or build shows
the Home tile again. `dismissedUpdateProvider` reads that identity and is
invalidated after a dismissal.

**Notice roles.** `NoticeIconDisc` (`common_widgets/notice_icon_disc.dart`)
is the circular icon mark shared by every notice surface and defaults to
`tonalControlFill` / `onTonalControlFill`, so notices follow the colour
style and the Controls (Accent | White) setting; no notice hard-codes a
colour. Transient notices (`_NoticePill` in `app_notice.dart`) are toasts on
the mini player surface (`MiniDockCard`: Corner Style control radius,
elevation 3, hairline and no shadow under OLED or Flat Surfaces), at least
48 dp tall, with no disc: info has no icon, success a check in the accent,
error an `error_outline` in `colorScheme.error` and a 48 dp close button
(`appNoticeDismissAction`). An action is an accent text button. A phone
stretches the toast between 12 dp margins; at 600 dp and wider it hugs its
content (480 at most), centred on the app window. A notice lasts 4 s, or 6 s
with an action, unless the caller passes a duration; an error has no timer.
The countdown pauses, keeping its remaining time, while the pointer hovers
the toast, keyboard focus is on it, or a screen reader has focus on it; it
resumes when the last of those lets go. The toast rises 12 dp while fading;
under Reduce Motion it only fades (120 ms, no travel). A swipe dismisses it:
sideways, down from the bottom, up from the top. The sync-failed card, the
Downloads paused card (Resume) and the download-folder hold card (Try
Again, Choose folder, Use App Storage) are `StatusCard`s (`common_widgets/status_card.dart`)
on the mini-player surface (`miniDockFill`), with the warning accent only on
their glyph. A `StatusCard` has a close button only when it has an
`onDismiss`; the paused and folder-hold cards do not, since they clear when
the cause does. `EmptyState` shows a 64 px tonal disc over its
title and a secondary-coloured subtitle.

**Notices are inline first (T4).** A success toast appears only when the
result is not visible where the user is looking; if the tapped control or the
screen already shows it (a download glyph or the album header's
`AlbumDownloadBadge`, a saved setting, a removed row, the Instant Mix and Same
Vibes buttons, the Reachable chip, the About update card), no toast is raised.
A failure the user must act on carries an action: the download-folder hold
opens Settings > Downloads and a rejected Last.fm key opens Settings >
Integrations (`NavService.openSettingsPage`). A transient, retryable failure
stays a plain error toast. Kept as toasts: failures and errors, queue and Undo
notices, the "queued" confirmations from the album and playlist context menus,
virtual-album and playlist downloads (they have no state on screen), the
playlist-created confirmation for an add-to-playlist or queue flow, rescan
results, radio, cast and folder notices, and the About update-check failure.

**Trending page** (`AppRoutes.trending`, `/library/trending`,
`NavService.openTrending`). `TrendingDetailScreen` shows
`RankedVirtualPlaylistContent`
(`features/library/presentation/ranked_virtual_playlist_content.dart`), the
layout extracted from the "This Is" page so both share it: artwork, title,
"Deezer chart • 100 songs • 40 of 100 available", Play/Shuffle/Download and
rows numbered by `ResolvedArtistTopTrack.rank`. Rows use the weekly
playlists' treatment (`TrackMatchStatusLabel`, shared with them): a song
still searched shows "Matching" and a disabled hourglass; one found nowhere
is faded with "Not on server" and a Search action; a playable song (library
or remote, with the Remote mark) plays on tap and opens the song menu on
long press, right click or its menu button. A remote song not stored yet is
stored as a provisional row first, as playing it would, so the menu's
queue actions work and its album and artist open as remote pages through
the server.

### Show Remote Results

Search can hide the server's remote-catalogue results (#1362). Schema 132 adds
`app_settings.show_remote_search_results` (default on, `showRemoteSearchResultsProvider`,
Settings > Home & Library > Search, searchable as `SettingsSearchItem.showRemoteResults`)
and the per-server `server_config.remote_catalogue_seen` (never reset; set by
`ServerDao.markRemoteCatalogueSeen` when any unfiltered `search3` answer holds a
remote item, read by `remoteCatalogueSeenProvider`; the row shows only once it is
true). `debouncedSearchProvider` and `searchLocalLibrary` (also the quick-search
preview) drop remote items with `isExternalCatalogSource` before ranking, so
`addLibraryArtistsDeezerFound` synthesises no `ext-deezer-artist-*`, and its
output is filtered again for cached remote artist rows; with the switch off `search3` is asked for 3x the page
(60) and the first 20 per type are kept. Diagnostics: `showRemoteSearchResults`
in the settings endpoint (`remoteCatalogueSeen` read-only beside it).

### Waveform seek bar data (#1359, phase 1)

Schema 133 adds five `app_settings` columns: `waveform_seek_bar` (`always`, shown as On, |
`off`, default `always`; #1391 retired `wifi`, which reads as `always` through
`SettingsRepository._choice`, so no migration), `waveform_style` (`bars` | `mirrored` |
`smooth`, default `bars`), `waveform_show_handle` (off), `waveform_stored_off_wifi` (retired
by #1391: unread, unwritten, kept so no migration is needed) and `waveform_desktop_bar` (off). Only `waveformStyle` travels with a Look (older Looks
without it leave the stored value alone). Diagnostics read and write the four live ones in the
appearance endpoint. Peaks are 100 ms RMS and peak bytes (-60..0 dB mapped to 0..255,
`waveform_peaks.dart`); `waveform_store.dart` keeps them in
`<applicationSupport>/waveforms/<sha1(songId)>-<fileSize>-<format>.nwf` (format v1: `NWF1`,
version, bucket ms, count, duration, song id, file size, format, byte pairs), written via
`.tmp` and rename. `WaveformStore.reconcile` deletes files with no `complete`
`cached_tracks` row; it does nothing when `cached_tracks` is empty or while a library
reset or cache upgrade runs. `waveformSweepProvider` (listened by `AppShell`, signed in
only) also keeps `currentWaveformProvider` alive, so the controller runs without a seek
bar on screen. The diagnostics `waveform` entry reports `effective` and `state` plus the
gate inputs (`eligible`, `casting`,
`decodeAllowed`, `songId`, `downloadStatus`).

Decoding (#1370): `decodeWaveform` asks Android's render engine or iOS's
`ios/Runner/WaveformReader.swift` (channel `com.navis.app/waveform`, `peaks` and `cancel`) for
bytes; desktop renders an 8 kHz WAV with libmpv and scans it. The iOS reader streams the file
through `AVAssetReader` as s16 PCM at its own rate and channels, one song at a time on a utility
queue, and never touches the audio session. AVFoundation goes by the file name, so a `.bin` or
misnamed cache file is retried through a temporary link named after its first bytes. A file it still cannot open answers `unsupported`
and the seek bar stays a line. All three use the bucket formula of `waveform_peaks.dart`.

Backfill (#1371): `waveformBackfillProvider` (`WaveformBackfill`, started and kept alive by
`waveformSweepProvider`) decodes peaks for complete permanent downloads that have none, one song at
a time with a 500 ms gap, off the Now Playing controller's path. Allowed while signed in, mode not
Off, supported platform, no Performance Mode, not casting and no reset or cache upgrade; it is not
network-gated (a decode reads a local file) and not charging-gated. Passes start when the sweep
finishes, when a `cached_tracks` change settles for 5 s, and when it becomes allowed or the
controller goes idle; a trigger mid-pass queues one more pass. The controller wins: while it is
waiting or decoding the backfill does not start a song, and a running backfill decode is cancelled
(never marked failed) and retried. On iOS it also stops while the app is in the background, so a suspended read never counts as a failure. It also stops for the whole sign-out (`sessionTransitionProvider` not idle, as for the controller), because the wipe deletes rows and peaks before the config clears; a decode that ends then writes nothing. Verified keys are remembered per session so later passes (every play touches a row) only stat new keys. A failed decode or write is skipped for the session; a download deleted mid-decode is not written. A file written for
the playing song shows when the controller next looks (song change). Diagnostics `waveform.backfill`
reports `running`, `done`, `pending` of the current pass.

Drawing (#1373): `WaveformTrackShape` draws a fixed bar count, whatever the width: 48 on a
phone row (36 dp), 64 on tablet and desktop rows (44 dp) and the desktop bottom bar
(`kWaveformBarsPhone` / `kWaveformBarsWide`, passed as `NowPlayingWaveform.bars`); bar width is 0.68
of the pitch and a quiet bar is never thinner than wide. The unplayed colour is lifted or lowered in HCT tone (`colorWithMinContrast`, hue and
chroma kept) until it reaches 3:1 (`kNonTextMinContrast`, WCAG 1.4.11) over the opaque `background` the
caller passes: the veiled cover (`NowPlayingArtworkLayerScope.backdropOf`) or the surface on Now Playing, the bar colour on the
desktop bottom bar and the surface in the Appearance preview. The played colour is never changed (#1421). `WaveformPeaks.barHeights` resamples the
stored buckets to that count: each bar is the loudest bucket of its span as linear amplitude
(10^(dB/20)), divided by the track's p95 (floored at -50 dB) and curved `^0.7`, so loudness
differences show. When the p10..p98 spread is under 6 dB the bars map p10..p98 to 0.15..1.0
instead, with a span under 3 dB treated as 3 dB so a flat master shows no fake structure. The appear (`MotionPolicy.waveformAppear`, 560 ms) is staggered left to right
(`waveformBarRise`: bar x starts at x * 224 ms, rises 336 ms, ease-out cubic; the playhead morphs in
during the first 40 %); Reduce Motion cross-fades in 200 ms (`stagger` off). Peaks decoded mid-song
appear once; stored ones, and song changes, show at once.

Settings UI (phase 5): Appearance > Layout > Now Playing holds Waveform Seek Bar (On / Off; no
network gate, a decode reads the file on disk), Waveform Style and Show Seek Handle, which hide
while Off (`waveformPlatformSupported` also gates them and the search availability); the desktop
bottom-bar switch is in Settings > Desktop > Player Bar and follows the Appearance mode. With Performance Mode on the mode row shows the same "Off while
Performance Mode is on" line as Dynamic Album Color and keeps the stored choice. All four rows
are search items (`waveform*`, value readout in `settingsSearchValue`); only the style is a Look
field, so `appearance_controls_audit_test.dart` lists it and no other waveform column.

### Deezer in Search

`deezer.searchRanking` (on by default; the Deezer service line says it sends
what you type in Search) ranks Search by Deezer's popularity and fills Top
Results. Schema 110 (`from109To110`) adds the key to `disabled_integrations`
for a profile whose Deezer service switch or Online services master was
already off, so an update never starts sending searches for someone who opted
out; damaged JSON is left alone.

`debouncedSearchProvider` (`features/search/presentation/search_controller_provider.dart`)
starts the three Deezer searches (`DeezerCatalog.searchArtists`, `searchAlbums`,
`searchTracks`, 25 results each, kept in memory only for 10 minutes per query
ignoring case and spacing, never in the disk cache, which stores keys in plain
text; an account change builds a new catalog and drops them) right after the local-only emission and in parallel with `search3`,
only when `IntegrationPolicy.allows(deezerSearchRanking)`; offline, a
Playlists or Radio filter and a missing server never reach it. A type filter
asks only that endpoint. They share the per-query `CancelToken`, so typing on
cancels them. After `search3` answers Search waits at most
`kSearchDeezerWait` (350 ms) for Deezer. In time: `matchDeezerSearchHits`
(`features/search/domain/deezer_search_boost.dart`) matches the hits to the
merged results and the second `rankSearchResult` pass uses the ranks
(`SearchPopularity`) as the tie-break inside a text tier, ahead of source and
server order, unranked items last; one emission carries the ranked results and
the Top Results: on All a hero and its relatives (`_topResultsOfAllKinds`). With
items named like the query (after `normalizeMetadata`) in two or more kinds the hero is
the one Deezer's first matched song points at (the song itself, else its artist, else
its album), unless that is remote while the server holds an exact-named item: then the
server's exact items decide, a song first. Otherwise the hero is the best hit (a name
equal to the query first, then the lowest Deezer position). The tiles are the hero's
relatives: a song's artist and album, an artist's top song and album, an album's artist
and top song. A song's or album's artist or album that the result lacks is built from the
ids the song or album carries (no art id; the tile reads the stored row through
`artistByIdProvider` / `albumProvider` as the pages do, else a remote item's own id).
A type filter keeps the first `kMaxTopResults` of that kind. The saved real answers in
`test/fixtures/search_top_results` pin the All picks (`top_results_fixtures_test.dart`). Late or failed: today's order, no Top
Results, and no later emission (a late answer is still kept for the 10 minutes,
so a rebuild of the same query can rank it at once). Matching reorders only (a hit with no
library or server item is dropped): songs by `ext-deezer-song-<id>` and by the
top-songs track matcher (`pickBestArtistTopTrackMatch`, per source group,
skipping karaoke, instrumental, tribute and cover versions the Deezer title
does not name), every copy sharing the hit's rank; artists by
`ext-deezer-artist-<id>` or loose name; albums by `ext-deezer-album-<id>` or
title plus artist; Top Results show the on-server copy before a remote one. One
exception to "only ranks": a Deezer artist hit naming a library artist the text
search missed (`addLibraryArtistsDeezerFound`) adds that artist. Independently of
Deezer, `searchArtistsLocal(includeInitials: true)` appends up to 5 library
artists whose initials equal a one-word query of 3 to 10 characters
(`artistInitials`, "cas" finds Cigarettes After Sex), derived at query time and
ranked right after exact name matches and above prefix matches and
popularity (the ranker's `initials` tier; popularity only orders inside it),
with one exception, `promotedInitialsArtists` (`search_result_ranker.dart`, the
one rule `rankSearchResult` and the Top Results hero share): an initials artist
outranks an artist named exactly like the query unless that exact artist is
starred, when the initials artist has Deezer fans (`SearchPopularity.artistFans`,
from the matched hit's `nb_fan`) of at least 10,000 and 50x the exact artist's
(an exact artist Deezer did not match counts as 0 fans), else, with no fans for
the initials artist (offline, Deezer silent, or it is not among Deezer's hits,
the real "cas" case), when its library `albumCount` is at least 3 and 3x the
exact artist's. Search holds the local-only paint for `kSearchFirstPaintBudget`
(400 ms) while the server and Deezer answer: an answer inside it is the first
and only paint; a later one paints the local results first and then pins the
first local artist (`pinFirstArtist`, and `pinnedHero` of `matchDeezerSearchHits`
for the Top Results hero), so the answer never flips what is already shown.
The same query also appends that artist's albums and songs
(`searchAlbumsLocal`/`searchSongsLocal` with `includeInitials`), and the
ranker puts any album or song whose artist name the query abbreviates in the
same tier, below an exact title match. The server's `search3` is name-only, so
initials are a library-DB match that the merged result keeps. `search.deezer`
(Deezer's own time and hit counts) and `search.deezerRank` (how long Search
waited and whether the answer was in time) spans on `IntegrationCallRecorder`
measure the cap. The Search screen draws Top Results in
`search_top_results.dart`: the first is a hero card (large cover, Play, Shuffle or
Like, More; a flat tint from the cover colour through `artworkSeedColorProvider`, which
shares `DynamicAccentColorCache` with the player's album colour), the others are
plain list rows (48 px art, title and subtitle wrap); on desktop the rows are a column
beside the card (3 : 2), on mobile they sit under it. A tap anywhere on the card or a row does what the result row's tap does (the
buttons on the hero keep their own action); the hero's More and a long-press or
right-click on a hero or row open the artist, album or song menu (album rows have no
menu of their own); Play and Shuffle on an album go through `playAlbumById`, which
fetches an album the library has not stored yet. The tint shares the player's colour
cache but reads the cover at the size the card shows (so the image cache serves it), only
where the next-song prefetch rule (`nextSongPrefetchAllowed`) allows; a cover that
failed is asked for again when the card is shown again. The hero art is inset 16 px in the
card with its own shape, set by `CoverArtImage.shape`: round for an artist (Artist Card
Shape), rounded for an album or song (Artwork Shape), 104 px for artist and album, 88 px
for a song and 64 px at text scale 2 or more; the rows' art follows the same settings at
48 px. The hero art asks for `kCoverArtStandardSize`. Cards follow Corner Style. A song
hero's text is a SONG overline, the title (two lines at most), the artist and the album
with the duration (each one line, ellipsized; a missing artist or album leaves no gap, and
the art stays on top); artist and album heroes and all rows keep the one-line subtitle.

## Update Checker

The in-app update checker lives in `lib/src/features/settings/`:

Settings › Integrations › Updates holds the automatic check
(`updates.automatic`); About keeps "Check now", which only the master and
`updates` service switches block.

The backend exposes `updateSourceProvider` (stored `UpdateSource`),
`effectiveUpdateSourceProvider` (forced to Porthorion outside stable), and
`updateHostProvider` for disclosure copy. The UI setter is
`ref.read(updateSourceProvider.notifier).setSource(UpdateSource.github)`; it
resets the effective-source cache and throttle before persisting through
`SettingsRepository.setUpdateSource`. The repository updates only a reserved `updates.source.github` entry alongside the integration
switches in `disabled_integrations`; absence means Porthorion. This metadata is
not an integration key or toggle. Existing transactional toggle writers preserve
it, and stale full-row settings saves cannot overwrite it. No schema changes.
`updateSourceAvailabilityProvider` reports `available`, `devChannel`,
`storeManaged`, or `unsupportedPlatform` for the separate UI implementation.

GitHub checks use the fixed latest-release manifest URL. Envelope verification
uses the unchanged pinned Ed25519 key before any tag, filename, hash or size is
read as trusted. A strict signed stable tag matching the signed version and a
safe signed basename form the GitHub release URL, which is checked again
against the selected source’s asset policy after remapping. Redirects are followed
explicitly with automatic Dio redirects disabled: only the selected source's
prefix and, for GitHub, its two exact asset CDN hosts are accepted. Integrity
verification covers the final bytes. A failure records the actual manifest URL
and never contacts the other source. Diagnostics show the selected manifest URL
even before a check; blocked redirects use the existing Dio fetch-failure path.
The check store records a channel/source
identity and resets cached envelopes and throttle on a change; old in-flight
checks cannot write a cache for a newly selected source.

Home and Library pulls (including Library tabs and Liked see-all pages) call
`checkForUpdatesFromPull`. This uses the same integrations policy and forced
check request, bypassing the throttle only when the master, Updates
service and `updates.automatic` switches are on. A temporary manual listener
keeps the auto-disposed provider active until it resolves and closes on
completion or widget disposal. Home uses its existing update tile; Library
shows an info notice, “Update available”, with a View action opening the
existing update dialog, once per available version and build. `UpdateInfo`
retains the verified manifest version and build in `notificationKey`, so a
newer dev build sharing a version can show another notice. `UpdateCheckStore`
reads and merges `lastCheckAt`, `notifiedVersion`, `verifiedManifest` and
`dismissedUpdate` in the same JSON file; all writers tolerate corrupt state
and preserve the other keys. Only Library notice calls record the notification
key after showing;
Home dismissal records its own tag and build identity. Null and error
results are silent. Neither refresh callback waits for the update check.

Automatic checks are throttled to one hour, or one day on dev-channel builds
("Check now" and pulls stay immediate). When a download answers 404 or 410
(the build was pruned or withdrawn), the open dialog runs one forced check: a
different build returns it to the confirm step, no update closes it with "up to
date", and the same build or a failed check shows the download error. Coming back to the app after at
least 30 seconds away invalidates `updateProvider` through the library sync
controller's existing resume hook, and the store's throttle decides whether
a manifest is fetched again. When the throttle skips the fetch,
`UpdateRepository` re-verifies the last signed envelope (`payload` and
`signature` base64 strings in `UpdateCheckStore`) through the same pipeline
as a fresh fetch. Both paths check the current channel, installed version
and build, install mode, Android installer and ABI, and signed asset
metadata before deriving `UpdateInfo`; equal-version builds qualify only
on dev/staging. Cached checks skip the HTTP request and fetch timestamp
write, and diagnostics mark them with `fromCache`. A transport failure
keeps the envelope; a completed fetch stores its envelope only if it yields
an update, otherwise it clears the cache. Home can retain an undismissed
update across cold starts inside the throttle window without trusting
unsigned derived fields.

- `data/update_repository.dart` — fetches the channel's signed manifest from
  the selected R2 or GitHub source (see [release-r2.md](release/release-r2.md)), verifies it,
  and selects the platform asset by manifest key using `detectInstallMode()`. Returns
  `UpdateInfo` (with `downloadUrl`, `assetFileName`, `sha256` and `size`) when a newer
  version is available. A manifest that fails any check is dropped (the reason is kept
  for diagnostics) and reads as "no update".
- `data/update_service.dart` — downloads each new desktop artifact into a fresh private
  `navis_update_*` work directory under `getTemporaryDirectory()`. POSIX downloads
  require `chmod 700` on that directory before writing any contents. Navis then
  verifies the artifact and applies the update. Diagnostics overrides of the temp base are
  preserved. Android retains `<cache>/navis_updates/` for its FileProvider.
  The service remembers the last verified digest/path in memory for the app session.
  A matching digest reuses the file only after checking its size and SHA-256 again,
  reporting completed progress without network usage. Missing or damaged files
  download again. A different digest removes the old desktop work directory
  (only the artifact on Android); deletion errors do not block the new download.
  Startup cleanup still removes leftover desktop work directories after relaunch.
  Distribution is resolved at runtime:
  - **Sideload Android APK builds** (`NAVIS_SELF_UPDATE=true`) download the
    APK and invoke the system installer via a gated `MethodChannel`.
  - **Google Play installs** (detected via install-source metadata, or Play AAB builds
    with `NAVIS_SELF_UPDATE=false`) open the Play Store listing instead of sideloading.
  - **Desktop** runs a platform-appropriate apply strategy:
  - **Linux Debian/RPM:** package ownership of `/opt/navis/navis` selects
    `linuxDeb` (`dpkg-query -S`) or `linuxRpm` (`rpm -qf`). One `pkexec /bin/sh`
    invocation copies the signed artifact into a root-owned `/var/tmp/navis-update.*`
    directory, rechecks SHA-256, and installs with `apt-get` (120-second lock wait)
    or `dnf`, then relaunches. An EXIT trap removes the root copy. Artifact paths,
    hashes and package kind are positional arguments, never script interpolation.
  - **Linux AUR/unknown package owner:** `linuxPackageManaged` shows the system
    package-manager instructions without downloading. Its offer uses `linuxBundle`
    for version/notes. See [release-linux.md](release/release-linux.md).
  - **Linux portable / Windows portable:** extracts the archive to a staging
    subdirectory of the downloaded artifact's private work directory, writes a
    self-deleting shell/batch script inside that same work directory, launches it
    detached, and exits. On Windows the script replaces the whole folder, so the Windows ZIP is not released. On Linux it replaces only
    the program's own files, by name, because the folder can hold the listener's files and
    even the library; any failure restores and reopens the old app. Rules:
    [release-linux.md](release/release-linux.md#updating-without-touching-the-users-files).
  - **macOS (`macosBundle`):** an app running from `/Volumes/...` or App
    Translocation is read-only, so the dialog asks the user to move Navis to
    Applications instead. Otherwise the zip is extracted with `ditto` and the staged
    `.app` must pass `codesign --verify --deep --strict` before Navis exits (else the
    update is refused and the old app keeps running). `UpdateScripts.writeMacosScript`
    then waits up to 20 s for the old pid to exit, moves the app to
    `<App>.app.backup`, moves the new app in, writes `pending` to
    `~/Library/Application Support/<bundle id>/navis-update-handshake` and opens it.
    The new app writes `started` to that file after its first frame
    (`MacosUpdate.confirmLaunch`, via `UpdateService.confirmMacosLaunch` from `main.dart`); the script waits up to
    30 s. If the marker never comes and no process runs from the new bundle (or
    `open`, a move or the handshake write failed) it writes `rollback`, moves the new
    app aside, restores the backup and reopens the old app; a new app that is still
    running is never rolled back. Every step is appended to
    `~/Library/Logs/Navis/update.log` (trimmed past about 100 KB). At each launch with
    no fresh `pending`/`rollback` handshake, `MacosUpdate.startupHandshake` deletes a
    leftover `.app.backup`. Operator view: [release-macos.md](release/release-macos.md#auto-updater-behavior).
  - **Windows installer:** launches the Inno Setup installer with `/SILENT /CLOSEAPPLICATIONS`.
    Its silent relaunch uses `runasoriginaluser` so Navis resumes without installer elevation.
- `data/update_install_mode.dart` — `UpdateInstallMode` enum and `detectInstallMode()`
  function. Detects the current install type from filesystem heuristics (e.g. presence of
  `unins000.exe` for Windows installer mode). Linux executables under `/opt/navis`
  query Debian then RPM ownership; missing commands or unrecognized ownership use
  `linuxPackageManaged`. The detected mode is cached for the process.
- `data/archive_utils.dart` — cross-platform archive extraction (`tar`, `ditto`, PowerShell
  `Expand-Archive`).
- `data/update_scripts.dart` — generates the platform-specific updater scripts (`.sh` for
  Linux/macOS, `.bat` for Windows). Scripts include rollback on failure and self-delete
  after successful update. Unix scripts retain `chmod 700`; their enclosing private
  directory protects them before chmod as well. Windows batch paths escape percent
  signs; `robocopy` codes 0–7 succeed, while codes 8+ remove the partial target, restore
  the backup, clean staging and the script, and exit without relaunching. The current
  backup is deleted only after a successful copy. A failed initial backup rename also
  aborts before copying.
- `domain/update_info.dart` — immutable value object with an `UpdateDelivery` mode.
  `downloadUrl`, `sha256` and `size` hold the direct asset URL and its manifest digest for
  self-update paths; Play redirects omit them.
- `domain/update_delivery_resolver.dart` — maps platform, build capability, and Android
  install source to `UpdateDelivery` (`selfUpdate`, `storeRedirect`, ...).

### Signed manifest and download verification

`UpdateRepository.checkForUpdate` reads
`https://downloads.porthorion.com/navis/channels/<channel>/manifest.json`, a signed
envelope (`payload` and `signature`, both base64). It accepts the manifest only if all of
these hold; each failure is recorded as a reject reason and nothing is offered:

- the Ed25519 signature verifies against `AppConstants.updateSigningPublicKey`
  (`invalid_signature`, `malformed_envelope`);
- `schema` is 1 and `channel` equals the build's channel (`unsupported_schema`,
  `wrong_channel`);
- `version` is newer than the installed version, or on dev/staging only, semver
  is equal and the optional signed integer `build` exceeds
  `PackageInfo.buildNumber` (`version_not_newer`). Stable and manifests without
  `build` use semver alone; malformed build values reject as `malformed_payload`;
- the platform's asset key exists (`missing_asset`). Keys are the `UpdateInstallMode`
  names, except that both `linuxPortable` and `linuxPackageManaged` read `linuxBundle`, with `linuxDeb-<arch>` (`amd64` or `arm64`) for Debian and
  `linuxRpm-<arch>` (`x86_64` or `aarch64`) for RPM. Packages never fall back
  across architectures or package families. Android's existing `com.navis.app/distribution`
  `getInstallSource` response includes `primaryAbi` from `Build.SUPPORTED_ABIS[0]`.
  For `arm64-v8a`, `armeabi-v7a` and `x86_64`, the updater prefers
  `androidApk-<abi>` when present, otherwise `androidApk` (universal). Unknown or
  unavailable ABIs also use universal. Dev manifests carry no `androidApk`, so on
  dev such a device gets no offer. This adds optional asset keys while
  retaining schema 1 and existing manifests;
- the asset URL is HTTPS under `AppConstants.updateBaseUrl`, and its `sha256` and `size`
  are well formed (`invalid_asset_url`, `invalid_asset_sha256`, `invalid_asset_size`).

A transport failure is not a reject: it surfaces through the provider's error state, and
a successful fetch keeps the check throttle. The release notes link comes from
the manifest's `notes_url` only when it is an HTTPS URL on `navis.porthorion.com`;
otherwise "Download Manually" opens `AppConstants.updateManualDownloadUrl`.

`UpdateService.downloadArtifact` refuses a URL outside the update host or a missing
digest, then checks the downloaded file's size and SHA-256 against the manifest before
returning its path. A mismatch deletes the file and throws `UpdateIntegrityException`;
the dialog shows "The update download was damaged. Try again." Nothing is installed or
extracted before that check passes, which replaces the old "smaller than 10 KB" guard.

`GET /v1/diagnostics/update` returns the last manifest check (URL, time,
`signatureValid`, `payloadVersion`, `assetKey`, `rejectReason`, `tag`) and
`POST /v1/diagnostics/update/check` forces a check through the same providers as
About's Check now. `POST /v1/diagnostics/update/download` forces a check and then runs
the production download and integrity check without installing anything; it adds
`downloaded`, `artifactPath` and `downloadError` (`integrity_mismatch` for a size or
SHA-256 mismatch). With the body `{"apply": true}` on desktop it then runs the production
apply (`applyDesktopUpdate`) after responding, which replaces the running build and exits;
if that apply fails, the GET route reports the error type in `lastApplyError` (cleared at the next apply);
this is how a clone proves the whole R2-to-installed path. The GET route is available in every diagnostics mode; the POST
routes are clone-only. See [release-r2.md](release/release-r2.md) for publishing and key handling.

### Write-access guard

Before starting any download, `UpdateService.canApplyUpdate(mode)` checks for
`pkexec` on PATH for Debian/RPM packages, without requiring `/opt/navis` to be
user-writable. Unknown package owners always return false. Missing elevation
shows the package-manager instructions. Exit 126 returns the dialog to confirm
silently; exit 127, or 11 (the root script found no `apt-get`/`dnf`), shows the
package-manager instructions. While the privileged installer runs, the
dialog reads "Installing the update. This can take a minute." for Debian/RPM modes
(other desktop modes keep "Applying update…"). Installer stderr is
logged before mapping these codes, since commands inside the root script can
also return 126/127. A root-side integrity mismatch keeps Retry visible so the
artifact can be downloaded and verified again; other installer failures show
an apply error with Download Manually. Shipped builds fix the elevator to
`pkexec`; `NAVIS_TEST_UPDATE_ELEVATOR` accepts one executable path for diagnostics
and is rejected by the release script.

For other desktop modes, the service probes the target directory for write
access (on Linux also `lib` and `data`, which must be real folders, and the executable must
still be called `navis`). If the check fails (e.g. app installed to
`/Applications` by an admin user, or a read-only portable location), the update dialog
shows a "Download Manually" prompt linking to the release notes page (or the website
download page) instead of attempting
a doomed automatic update.

### Startup cleanup

`UpdateService.cleanupStaledUpdates()` is called on every desktop app launch. On Linux
it removes the updater's own leftover `.navis-update` in the app folder (never one with an
unfinished swap, and never a `*.backup` folder); on macOS, the leftover
`.app.backup`. It also removes leftover `navis_update_*` directories
under the same `getTemporaryDirectory()` base, including legacy staging directories.
POSIX cleanup checks the directory owner against the current UID; Windows uses its
per-user temp base. Cleanup skips symlinks, does not follow nested symlinks, and
ignores individual deletion errors. Updater scripts may leave the private work
directory for this startup cleanup.

### Release transport credentials

The optional Forgejo bridge in `tool/release.sh` supplies its Authorization header
from a mode-600 file in the private release secrets directory via curl `-H @file`
(requires curl 7.55 or newer). Release creation and asset uploads share that file;
the existing EXIT trap removes the directory on success or failure. The token is
not passed in curl's command-line arguments.

### Update channel

The update channel (`stable` or `dev`) is baked in at compile time via
`--dart-define=NAVIS_UPDATE_CHANNEL=dev`. The channel selects the manifest
(`channels/dev/manifest.json` or `channels/stable/manifest.json`), and a manifest whose
signed `channel` differs is rejected. This ensures sidecar/dev builds never suggest a
stable release as an upgrade. Builds with another channel name (for example `staging`)
read that channel's manifest; see [release-r2.md](release/release-r2.md).

Navis ships no Last.fm API key: no build script bundles one, and the key
Last.fm features use is the one the user saves in Settings > Integrations.
`AppConstants.lastFmApiKey` reads a plain `NAVIS_LASTFM_API_KEY` dart-define for
local development only and is empty in every shipped build. See
[ci-cd.md](development/ci-cd.md#lastfm-key).

### Recommendation sessions

Song-based **Server Mix** and **Same Vibes** (through Deezer or, with a user
key, Last.fm) are the Instant Mix modes. The Settings › Integrations › Instant
Mix picker chooses among them (`preferredMixModeProvider`); Server Mix is used
when chosen or when neither source is allowed. Server Mix calls the standard Subsonic
`getSimilarSongs2` endpoint (first `getSonicSimilarTracks`, AudioMuse, when
the server advertises the OpenSubsonic `sonicSimilarity` extension; any error,
404 or empty result falls back silently inside `SubsonicApiClient.getSimilarSongs2`,
so Server Mix, the Same Vibes server top-up and Home discovery all use it), then the original `getSimilarSongs` when
unsupported. The existing Navidrome `getInstantMix` endpoint is a final
compatibility fallback only when both standard endpoints are unsupported.
Without the extension the client makes no sonic request and never attributes
server results to AudioMuse.

A mix starts from the song its caller chose, which need not be the one
playing (Android Auto starts mixes from browsed songs): the first refill uses
the requested seed. Later Server Mix and Last.fm refills follow the current
song; Same Vibes through Deezer stays on the mix's anchor (below). Starting a mix
keeps only the seed in the queue, clearing deferred played history and upcoming
songs even when the player already holds only the seed, so the first refill
treats only the seed as already queued; songs from an earlier mix still behind
it are fair recommendations again. A seed that is neither playing nor queued is stored
provisionally first (the `getSong` answer, under the requested id; Server Mix fetches it
only then) because the player loads it from the database, through
`QueueController.ensureSeedLoadable` for every mix mode; when it cannot be stored
the mix ends and the queue stays as it was (#750, #751). Similarity endpoints know only server ids, so a remote
seed (an Octo-Fiesta `ext-` id) mixes from the library copy `getSong` maps it
to, when the server has one. `RecommendationService.libraryCopyId` owns that
lookup for both recommendations and the Server Mix seed-availability provider.
Server Mix asks for that copy before reporting unsupported, and Same Vibes looks
it up (even while the remote seed plays) for its server fallback. Neither mode
queues the copy or the remote original right behind the seed. A remote seed
without a library copy never borrows the similar songs of an unrelated queue
neighbour. Same Vibes tells queued and merged songs apart by one identity,
`sameVibesCanonicalSongKey` (`normalizeMetadata` artist and
`songVersionTitleKey` title), so "Song", "Song (Live)" and "Song - Sped Up"
are one song while a Japanese and an English edition are both kept. The mix
remembers every song it queued (`_mixSongIds`) and its key (`_mixSongKeys`)
for the whole session, so a song that played and left the queue is not queued
again; the memory is in-session only. Sped-up, slowed, nightcore, reverb, 8D,
karaoke and instrumental versions (`isJunkSongVersion`) are dropped unless the
seed is one. Before any library search the mapper also drops remembered songs,
junk versions, second versions and more than three candidates per artist, and
each chunk takes two songs per artist and no artist back to back
(`spaceByArtist`, `ArtistSpacing`, shared with Personal Radio), relaxing to
three, then any number, then back to back instead of queueing fewer songs.
Deezer's artist radio is asked for 40 songs and the server fill for 20.
Songs are appended as library matches resolve, not once at the end: each group
of five searches that resolves becomes one `appendRecommendationTracks` call
(then the server fill, if the mapping fell short), capped at ten per refill.
The artist order carries across chunks, so a chunk avoids starting with the
artist the previous one ended on. The seed is retained once, just before the
first append that has songs. One run streams per refill (`refilling` blocks
low-water refills until it ends), every append and bookkeeping step re-checks
mix ownership, and a failure after the first append ends the run as a success
(no restore, no error). When the run ends, a refill the user's skipping made
due meanwhile starts. The refill record in the mix diagnostics shows `chunks`
and `firstAppendMs`.

Home and Android Auto **Instant Radio** use `PersonalRadioNotifier` and the
queue-independent `RecommendationService`. Radio starts with likes and up to
60 distinct recent songs, combines server and Last.fm library matches with
familiar anchors, and fills remaining positions from eligible local songs.
Home captures Liked only and Downloaded only at start. Offline playback uses
verified permanent downloads and, unless Downloaded only is selected, valid
rolling cache files. Android Auto starts the same policy without Home filters.
The audio handler requires Personal Radio and preferred-mix callbacks at
construction so these actions also work before the Flutter shell registers
its callbacks.
The Home action awaits an actual queue insertion before opening Now Playing.
Personal Radio, Server Mix and Same Vibes start background refills with four
tracks remaining after the current song (`kRecommendationRefillLowWater`);
Same Vibes queues up to ten songs per batch (from at most twenty Last.fm
recommendations, or the ranked Deezer pool); a shortfall is topped up from the
server's similar songs. An unavailable Next at the Personal
Radio queue tail records one pending skip in the notifier and starts the
existing refill if one is due. After a successful recommendation append, it
advances to the first inserted track only while the same session owns the queue
and the requested tail occurrence is still current. Leaving that occurrence,
stopping radio or replacing the session drops the pending skip; repeated Next
requests while waiting do not skip multiple newly inserted tracks.

`RecommendationSessionCoordinator` owns one generation and cancellation scope
across these automatic modes. Each initial fetch and refill uses its own cancel
token, tracked by the session only while in flight and released on success or
failure. Ending a session cancels its in-flight requests; later requests receive
pre-cancelled tokens. Completed refill responses are not retained by the session.
Replacement queues, queue clear, internet radio,
server session changes, sign-out, or another recommendation activation
invalidate ownership. The queue controller checks ownership within its
serialized recommendation append and reports IDs actually inserted. Every
initial failure reports the session `failed` with an error category, so its
status never stays `preparing` after the mode gave up. Starting a mix supersedes
any refill still running for the previous one: the new session's first refill
starts at once (only a refill of the same session blocks another), and the
superseded refill's songs, errors and retries are dropped by session identity:
none of them may change the new mix's queue (retain or append), state or session
status. A failed initial fetch leaves the existing queue alone; failed initial
queue commits attempt to restore the previous queue and play state. Persisted
recommendation tracks restore as an ordinary queue after restart, without
restarting refills.

Server Mix refills seed on the current song. Same Vibes keeps two seeds: the
**anchor**, the song the mix was activated from (whatever its kind, remote
songs included), and the **trigger**, the song playing when a refill fires.
Deezer-sourced Same Vibes ranks from the anchor for the whole mix, so a mix
that drifts to other artists keeps its character; Last.fm-sourced Same Vibes
asks about the trigger as before (anchoring it was never judged blind and is
left out). The trigger is also the park and retry key. A refill that
queues nothing without a failure (Last.fm has no or only queued similar songs,
the server has none left, or the seed is not server-addressable) is not a
failure: the mix parks on that seed, with no retry timer and no failure count,
and refills on the same song return at once. The next current song unparks it
and the refill runs normally. A refill that lands inside the 1.2 s block after the previous one is
not dropped: one timer re-checks the queue when the block ends. Only real failures retry with backoff: Last.fm
network or parse errors and other API errors than "track not found", server
fallback errors, and for Server Mix a connection failure. Five consecutive
failed refills (`retryExhausted`) park the mix the same way, silently, and the
next current song re-arms it with a fresh failure count; starting a mix again
also re-arms it. When the park is on the last song of the whole queue and
repeat is off, nothing can extend the mix, so it stops: Same Vibes shows
"Same Vibes stopped." and Server Mix ends silently. A mid-mix Server Mix
refill timeout (30 s) counts as a failure and retries quietly; the timed-out
fetch is abandoned, so its late answer, even one already waiting to be
appended, queues nothing and counts nothing. Initial-refill failures, the
initial-start timeout, terminal Last.fm errors (invalid key, rate
limit) and a server that lacks the similarity endpoints still end the mix with
their notice. A remote song without a library copy has no similar songs of
its own, and never borrows a queue neighbour's: Server Mix only parks. Same
Vibes fills from the server for either source: it asks the server's similar
songs for the anchor (or its library copy) first, then for the trigger when the
anchor added nothing (all queued, gone from the server, or a failed ask), so a
mix of remote songs keeps growing; when the trigger is the anchor (the initial
refill) there is one ask. A failed ask of either, with nothing queued, retries
like any failure; a gone anchor (404) or an empty result is not a failure and
parks on the triggering song. A remote anchor without a library copy goes
straight to the trigger.

The Deezer source (`SameVibesDeezerPool`, one per mix, created by the mix's
first Deezer leg, dropped when the mix ends) resolves the anchor artist once,
fetches its artist radio, its twenty related artists and, for the six nearest,
a radio and a top-five list, plus the anchor's track and the features (BPM,
release date, explicit flag) of the likeliest candidates. `rankSameVibesPool` weights the lists
by related-artist rank and shifts the order by the feature distance to the
anchor; the ranked order is what the mapper queues. The first batch is
foreground and ships at a 2.5 s soft deadline with the lists that have arrived
(inside the 6 s leg timeout); everything later is background under the mix's
cancel token. Each later refill awaits `topUp` (repairing failed lists and
fetching features, up to 12 s; a slow top-up keeps running and the next
ranking uses what has arrived) and asks one fresh anchor radio. Requests go
through the Deezer client's limiter, in the background without quota retry
(the seed-track search included): a quota answer is not retried and skips
Deezer for that refill (the server fills, the mix keeps going). Stopping the
mix cancels the pool. A refill leg's 20 s timeout cancels only the requests
that leg started (the anchor and liked radios); the shared top-up belongs to
the mix, so a later refill reuses it. While the anchor's metadata is unknown
(a failed lookup) the Deezer leg is skipped and each refill asks again; the
pool is never built from the trigger song.

Played-through songs refine later Deezer refills. A mix song (never the anchor)
counts when the player leaves it after reaching the scrobble threshold (half the
song, capped at four minutes; `reachedScrobbleThreshold`, shared with
scrobbling); a skip never counts and never moves the anchor. The snapshot's
position is not refreshed on every tick, so the notifier adds up the time
listened from `playbackPositionProvider` (a container-level listener kept open
while a mix is active, so no UI listener is needed): a tick counts only when it advances
the position by up to three seconds, so a seek, a backwards jump or a stale
tick of the previous song never credits a skipped song. This is stricter than
scrobbling: a seek past the threshold followed by a skip does not count. The signal is recorded
before the notifier's early returns, so a song finished during a refill is not
lost. A refill takes the last two played-through songs whose artist is in the
pool's neighbourhood (anchor artist plus related artists), asks each artist's
radio, and ranks those lists with the pool's. Last.fm mode ignores the signal.

Known unjudged area: on library-only servers most of a batch is the anchor's
server fill, which no blind test covered (the judges saw Deezer-only lists). A refill that parks on the last item with repeat off
ends the mix right away, provided that song is still the playing one; a skip
made while a refill runs is re-checked as soon as the refill parks.

Personal Radio retries with the same backoff and stops refilling at
`retryExhausted`; later playback snapshots, a cleared error notice or an
expired backoff do not resume it. A verified network recovery re-arms its
exhausted refill within its existing recommendation session, but only after
network failures; rate limits, invalid keys and unsupported servers keep their
backoff. Starting a mix again also re-arms refills.

## Startup and resume evidence

`AppLogger` also keeps the recent logs of the UI isolate in memory in every
build mode, independent of the console filter: a ring of 300 warnings and
errors and a separate ring of 200 info lines (so sync's per-request info cannot
evict a warning). Debug and trace are not captured. Entries are capped (4,000
characters with a 15-line stack for warnings and errors, 500 for info; cut
marked `… [truncated N chars]`). Warnings and errors are redacted before the
cap (only the first 2x the cap, so a huge message stays cheap); every entry is redacted again, one at a time, at export by
`redactDiagnosticsText` against the live server host and every server host seen
this session. The same pass replaces the user name in `/home/<name>`,
`/Users/<name>` and `C:\Users\<name>` paths with `~`. Residual risk: a bare
host the app never saw as a server URL (a redirect or mDNS name in an error),
or a free-text user name, can still appear. Uncaught errors and
`FlutterError.onError` are recorded.
Settings -> About -> Save Recent Logs writes `navis-recent-logs-<stamp>.txt` on
every channel with the same file picker as the playback trace;
`GET /v1/diagnostics/recent-logs` returns the same text. Logs of other isolates
(Isolate.run helpers, the Android WorkManager engine) are not included.

`AppLogger` writes typed, identity-free startup events to a private app-support
ring (`startup-timeline.jsonl`, up to 200 events and 32 KB). Native WorkManager
records entry and terminal outcome, including pre-engine deferrals/failures,
in its separate locked ring (`startup-worker.jsonl`, up to 100 events). Copy
validates both schemas and merges them by time, staying below 64 KB. Events
include process startup, warm lifecycle changes, bootstrap attempt/timing and
failure category, queue restoration timing, reconciliation results and restart
use. URLs, accounts, tokens, titles and media IDs cannot be passed to this API.
Nothing is uploaded automatically; the privacy diagnostics text describes local
retention until copying.

The LibrarySyncController lifecycle listener maps the app lifecycle to
foreground through the pure `librarySyncForegroundFor`: foreground means the
user can see the app. On mobile only `resumed` is foreground (`inactive` is the
app switcher or notification shade). On desktop `inactive` is a visible but
unfocused window, so `resumed` and `inactive` are foreground and only `hidden`,
`paused` and `detached` background it; otherwise `librarySyncWorkAllowed`
would defer an opened album's hydration while the window is unfocused (#349).
Resume and background run once per foreground change. A desktop focus flip
keeps foreground true and runs no database or worker reconciliation; when focus
returns after at least 30 seconds it only refreshes the update check and
network state and re-arms the periodic sync timer (a lock or sleep can leave
that one-shot timer late). The 30 seconds run from the focus loss, also when
the window is then hidden, and a restore that lands unfocused starts its own
focus-loss mark. The listener also captures the writer
connection's `PRAGMA main.data_version` before backgrounding. Resume compares it
on that same connection using a short exclusive Drift scope, not a pooled
reader. An external commit announces all mapped tables once (SQLite supplies no
table list), so existing subscriptions re-query, invalidates identity caches,
reapplies durable aliases and reloads persisted sync state. Checks are bounded,
coalesced and do not recreate the database or sync engine. A resumed foreground
worker with a live durable Android lease or an unfinished recent start keeps a
one-second reconciliation timer until completion or expiry. Each tick reads
worker completion before comparing data_version, including a final comparison
when the run ends. The timer stops on backgrounding, session change, disposal,
or worker completion, with a nine-minute observation budget; it is not a
permanent database poll. Every foreground resume restarts observation independently
of an in-flight connectivity/reachability reconciliation. After at least 30
seconds away, the same reconciliation refreshes connectivity and native
metering through their existing providers, then joins the existing reachability
probe. Initial connectivity also includes a fresh platform check. Subsonic
transport timeouts/connection closure retry only read-only GET endpoints;
mutating GETs such as scrobbles and playlist edits are never replayed.

Both the native audio-service probe and Dart's `defersBackgroundSync` policy
reserve priority for playing/loading/buffering. A paused queue remains visible
and published while allowing background sync. The playback wakelock is held
only while playing (see Silent playback recovery below, #457).

## Data Flow

### Silent playback recovery

Android declares the app-owned `com.ryanheise.audioservice.NavisAudioService`
subclass. `NavisApplication` redirects audio_service 0.18.19's explicit browser
binding, and the service redirects its hard-coded foreground start, to this
component. MediaBrowser discovery, notification controls and Android Auto still
use the plugin's media session. After `super.onCreate()`, the subclass restores
a missing static listener only if the plugin retains its handler interface.
One guarded reflection method owns the two private listener accesses; a JVM
contract test checks their names, static modifiers and listener types. The `setState`
override releases the plugin's partial wakelock (through the vendored plugin's
package-private `releaseWakeLock()`) whenever playback is not playing, because the
plugin releases it on pause only when `androidStopForegroundOnPause` is true;
the lock is held only while playing. The
recovery custom action forces the Dart projection to republish metadata, the windowed
queue and playback state even when their identities have not changed. No plugin
removal or engine reattachment occurs.

Vendored just_audio abandons denied audio-focus requests, then retries twice
with 200/400 ms delays. Exhaustion completes Play with `AudioFocusDeniedException`.
just_audio reports `playing` only once focus is granted, so a load during the
request cannot start native playback and a denial never publishes Playing.

A song the user taps in a list (`replaceQueue`/`replaceQueueWithData`) is
retried once, silently, when the replacement ends without its start song
reaching phase 1 and no newer user action (tap, skip, pause, stop, clear)
happened; the drop is traced as `userPlayDropped`. A drop of the retry throws
`PlaybackSelectionDroppedException`, shown as "Could not play {title}. Try
again.". A tap whose phase 1 has not begun after 8 s (the lane is busy; the
handler marks phase 1 begun just before the start song's load) is traced as
`userPlayStalled` and reported once; from then on it is never retried and never
reported again, and a slow load after the marker is no stall. The retry can
double the wait (up to two load timeouts) before the notice. Automatic resume and failover
use the private replace path and are never retried.
Navis retains the requested transport generation and retries silently with a
1–8 second backoff for at most two minutes (`NavisPlaybackTimeouts.focusRetry`);
it then stays paused, publishes the paused state and records the timeout in the
startup timeline. The retry state clears when a playback event reports the
granted focus. Pause, Stop, selection and disposal cancel pending intent;
transient interruptions block automatic retries until they end, and the resume
then gets a fresh budget. While a retry is pending the media button cancels it
like Pause, and Play asks again at once within the same budget; a Play that
instead re-arms song recovery leaves no budget behind for later automatic plays. An explicit
Play (app, notification, media button, Android Auto) overrides a transient
interruption: it abandons the cached focus request and asks again. A late
denied activation cannot release a newer Play's focus. Permanent focus loss
still permits a later explicit Play.

Lock-cache origin and range fetches have cancellable 15-second connection and
header deadlines and a 30-second body-progress deadline; the header deadline of
a remote catalogue (external) song is 60 seconds
(`PlaybackSourceResolver.remoteHeaderTimeout`), because such a server sends no
headers until it holds the whole file and a shorter deadline would drop the one
fetch while the player's 8-second retries start another. Failed partial files
are discarded and requests may restart. An origin disconnect or body-progress
timeout fails streams served from the main lock-cache body; independent origin
ranges keep streaming. Each beyond-cache range has one consumer and owns its
origin client/subscription. The local response's completion, error or disconnect
cancels that range; removing or disposing its source cancels every remaining
range. A range body error aborts its local connection and lets Media3's existing
known-length retry reopen through the proxy. The proxy aborts failed client
connections without a terminating chunk so Media3 reports a load error and
position-preserving recovery runs instead of advancing early. The URI/header
proxy also aborts origin body errors rather than entering its HTTP/0.9 fallback.
Short sized bodies fail too; complete bodies close cleanly. Radio keeps native
retries and the URI proxy has no added body deadline. A later lock-cache request
refetches the source using the existing cleanup path.
`networkReconciliationProvider` shares the existing bounded connectivity,
metering and server-reachability check
between resume and playback, and reports device connectivity separately from
server reachability. Scoped container subscriptions keep these bounded
checks active even when UI provider listeners are paused, and metering is read
after connectivity settles so a retired future cannot stall reconciliation.
`networkReconcilingProvider` is true while that check runs: the download and
scrobble readers (`networkSettled`) then report not settled, so downloads admit
no new workers and requeue a failure without spending a retry, and scrobble
dispatch returns before touching saved deadlines. Each service is kicked once
(`processQueuedDownloads`, `flushDue`) when the check ends. The hold is bounded
to 15 seconds and clears itself, recording a `resumeReachability` timeout in the
startup timeline; running download workers are never cancelled.
Downloads also yield to a loading song: `downloadServiceProvider` listens to
`playerStateProvider` and passes only "loading, not radio" plus the song id to
`DownloadService.yieldToPlayback`. New workers wait while the stream loads, at
most 15 seconds once per track, and the pump restarts when loading ends or the
bound passes. Running workers continue and live radio never holds downloads;
the permanent download → rolling cache → stream order is unchanged.
Android plays 16-bit through Media3's own `DefaultAudioSink` by default. Builds with `NAVIS_FLOAT_OUTPUT=true`
(#1428) use a vendored copy (`NavisAudioSink`) that runs the Navis chain (Sonic, pitch, EQ) on float PCM; only a
high-resolution source asks its decoder for float. A refused float output, or a float-labelled decoder buffer that is
not float, switches to 16-bit natively and `_rebuildPlayerWithoutFloatOutput` rebuilds once (EQ kept).
A DSP or float failure that arrives through the error stream rebuilds and reloads as `fill` work on the queue lane,
so queue commands wait for it. Superseded by a newer command, the reload still loads the rebuilt player but does not
itself start playback or publish the old current song, and it saves the queue only when it dropped songs and the newer
command keeps that queue. An explicit Play pressed meanwhile still plays the old queue until the newer one loads.
A queue load on a player that holds no sources yet, or whose rebuild volume write never landed, writes the level of
the song it starts at before the load can sound, so a superseded load leaves that song at its own level.
See `third_party/just_audio/NAVIS_CHANGES.md`.
Native just_audio error fields and legacy stream errors share one recovery
path; repeated native error data is deduplicated. Android captures ExoPlayer's
current position before publishing an error and switching to idle, so recovery
uses the native failure position rather than the last ready-event position. An offline song retains its
position and play intent without spending the reload retry. The pending request
belongs to that song: a natural advance or queue edit that changes the current
song drops it. Before reloading, recovery checks that the player is still idle,
loading or buffering, so a stream that recovered by itself is never reloaded or
rewound. Pause and Play supersede the pending request. Play on a remote song
whose native player reported a failure re-prepares it once, at a seek target
that is still waiting or else at its position, and waits again while offline;
a song that was never prepared (gapless off) simply plays. The handler records
the failure itself and forgets it at the next queue load or player progress,
because just_audio keeps an old error code on an idle player after a new load.
A seek during the wait moves the recovery target instead of seeking the failed
player, and still applies if the song plays again by itself, including when
Play arrives while the network check runs. While a load or another seek owns
the song, Play and seek take their normal path; a Play during a reload starts
the reloaded song. If the reloaded song fails again while the rest of the
queue is still loading, the Play waits and restarts recovery once that load
completes; only an error-free event that is not idle clears the failure. Song and station state remain buffering while waiting, preserving OS
transport controls.

On Android, a cut Opus transcode that the lock-cache download is receiving
(an unknown-length `OggS` body) is spliced instead of failing. The vendored
`LockCachingAudioSource` takes a `continuationUri` callback; the resolver sets
it only on Android for an Opus transcode on a server with `timeOffset` support,
using the same URI builder as the offset stream. On an origin error or a body-progress
timeout the source requests `timeOffset = floor((lastGranule - preSkip)/48000) - 1`
(one second of decoder pre-roll) and feeds that body through `OggOpusSplicer`
into the same `.part` and client fan-out: it forwards only complete pages, drops
the continuation's OpusHead/OpusTags pages, rewrites serial, page sequence,
granule and CRC, and drops packets that end at or before the delivered granule.
A successful splice gives the player one stream without a song reload; a short
buffer can still rebuffer. Repacking splits at packet boundaries to respect
Ogg's 255-segment page limit. Packet durations must divide a whole second
exactly: 60/80/120 ms layouts are refused rather than overlapped. A last delivered
page ending mid-packet cannot continue and falls back to the original error
path; this can occur with larger page sizes/high bitrates. End trimming changes
only the final granule, preserving shorter packets before the trimmed tail.
A cut after EOS never requests another continuation.
At most two continuations per fetch. Playlist removal, clearing and replacement
keep whole-file caching for both plain and opted-in sources. Player disposal
cancels opted-in splicing sources; plain sources retain the base whole-file
caching semantics. Range requests are cancelled in either case. Explicit
cancellation races connect and headers, disarms the setup timer, and produces
no failed-splice trace. Each attempt resets its dropped-packet count before
connecting, including failed setup attempts. Continuation connect plus headers share a six-second
deadline, allowing measured Navidrome
startup while staying below Media3's eight-second loopback read timeout.
Continuation body progress uses the source's normal `bodyProgressTimeout`
(30 seconds by default, honoring shorter configured deadlines). A clean
continuation EOF must include complete packets and an EOS page, even when HTTP
closes cleanly at a page boundary; otherwise it refuses, deletes the partial
file, and reports the original cut error and stack. A data-less EOS page is
rewritten with the delivered granule; an EOS already delivered is not repeated.
A continuation EOS page whose audio is wholly overlapped (the original delivered
its final audio page but lost its separate empty EOS page) emits one data-less
EOS page at the delivered granule, so the published file always ends in EOS.
A cut before the first audio page, a header mismatch or an unplaceable packet
uses the plain failure cleanup (`.part` deleted). Until rewritten audio has
been delivered, fallback forwards the withheld original tail before surfacing
the original cut's error object and stack. Once rewritten audio is delivered,
that prefix cannot be rolled back or followed by the original partial page;
a later failure keeps the delivered prefix and still surfaces the original
cut error. Cancellation during pre-listen file I/O discards the partial file
and never publishes progress 1.0. Media3 never checks serial or
sequence after the first headers, which is why the splice is a same-stream
rewrite and not a chained stream. Each non-cancelled attempt reports an
`oggSplice` transport trace event. Other formats, known-length responses and desktop (mpv reads the
origin directly) keep exact-position recovery.

A native auto-advance (including Repeat One) or final-item
completion can hide a cut transcode as a clean EOF, on every platform (#527). Navis compares the departed
occurrence's last backend position with its authoritative `MediaItem.duration`.
A remote transcode or offset continuation ending more than 10 seconds early,
with known metadata duration and server `transcodeOffset` support, consumes
the same song/transport-generation retry allowance and reopens that occurrence
at its whole-second song position, from the completed cache file when the
sidecar's re-download has already finished (it usually has, since mpv drains
the cut stream after the sidecar restarts the whole transcode). Healthy play
before the cut does not excuse the premature end; the existing healthy-play renewal still
applies after recovery. Native duration and the interpolated desktop clock do
not establish the departure position. On mobile the stamp the retry reads is
stale (on iOS the advance event keeps the old stamp; on Android the previous
event's stamp is the stale one), so capture samples the player clock (at most
about 200 ms old, from the position sampler) and the retry's invalidation
guards compare that sample's Dart time; the successor-publish yield is
unconditional so the discontinuity claims the cut first. A queue replacement is
not a cut: while a counted source apply is in flight, or the native item is
idle or loading, mobile capture records nothing (an index event also clears the
held occurrence) and the retry is refused, because the player still reports the
previous item's position under the new sequence. On mobile the cut
response of a lock-cached stream has no length and is committed to the rolling
cache as a complete file, which the resolver would prefer to any stream; before
reopening, the retry therefore evicts that song's rolling entry
(`RollingCacheManager.evictRollingTrack`, never a permanent download; it first
awaits that song's pending registration so a late one cannot add the file back) so the
reopen streams at the cut offset, and defers its pause by a microtask because it
runs inside the player's synchronous event dispatch. The just_audio fork treats
a zero platform duration (iOS, for an unknown-length stream) as unknown, so the
position is not clamped to the offset. Position/index events capture the native
source occurrence, its source metadata and last backend position. Artwork
refreshes can replace `MediaItem` copies without changing that occurrence;
duplicated songs remain distinct native sources. Queue edits, replacements and
explicit navigation invalidate the capture, including delayed discontinuities
whose previous backend event predates the edit. A cut during queue tail release,
trim or fill retains the source occurrence and departure position while that
lane finishes. An edit publishes the new list before the player's new row, so
until then the old row still means the song that plays: just_audio reports no
advance for it, the capture keeps its occurrence, and the desktop adapter sends
no event during the edit and one at its end, with mpv's own row. Otherwise
rows filled in front of the playing song read as advances and the retry reopens
another song. That allowance applies to background queue work only: while a
navigation is in flight (`_navigationInFlightRevision`) the busy lane and
load flag belong to it, so the departed song's end or index event is never a
premature cut and is not reopened. The flag covers every
`_applyNavigationDecision` path, not only user skips: natural tail
continuation, the shuffle next pass and the failover skip, plus the queue
rebuild of a far jump. During those paths and during `_releaseTail`, a real cut
on the new song advances instead of being retried, as before the allowance. The
flag is cleared when the navigation ends or is cancelled before it runs. A
lagging departed end after that is refused because the target's occurrence has
replaced the captured one (the seek's index event, or `_completeQueueLoad`'s
capture), so its source no longer matches the departed index. A real cut on the new target after
the skip still retries. Recovery then rechecks the source identity, load generation
and seek ownership before reopening. An append that preserves the classified
occurrence does not cancel recovery; an edit or selection that retired it
cannot reopen it. When cancellation retires recovery, shared cleanup waits for
its native pause acknowledgement and releases the pause on the surviving source
only while its player, load and seek ownership remain current. The latest Pause
keeps it paused; newer work and a quietly stopped failed source keep ownership.
Metadata stays with the departed occurrence throughout the wait. Native source
tags supply occurrence metadata when a background mutation temporarily leads the
Dart mirror; completion is still classified while that mismatch suppresses ordinary
player events. New background releases and trims wait for the reopen.
On classification the native player pauses before source resolution, and the
departed occurrence keeps metadata authority and its existing scrobble/history
session. Successor index events cannot publish a new session, Now Playing or
history entry; a last-item cut cannot submit a completion scrobble or publish
completed state. Desktop index events yield one microtask so a same-turn
index/discontinuity pair works in either order; real just_audio emits the
discontinuity first. Android keeps its immediate index handling. Queue
completion and deferred continuation wait while recovery runs. Play during
resolution only records the latest play intent, without starting the successor
or restarting a completed queue; all shared play paths, including audio-focus
resume, defer native playback until the source is ready. The reopened occurrence
honours the latest intent. Once its source is ready, Play resumes it normally
while seek settlement runs.
A newer seek or skip takes over from the reopen; if a seek arrives while the
departed occurrence is resolving, that occurrence loads before the newer seek
applies. If the older reopen fails, the newer seek retains the departed
occurrence until its own source is ready. A Pause only changes the intent the
reopen lands with. A failed or unbuilt reopen retains failover ownership after
deferred Play/Pause commands, using the latest explicit play intent. It uses
the existing bounded silent failover; a failed final song stops quietly until Play reloads it.
If native loading already replaced the playlist with the failed song alone,
recovery keeps that song materialised and defers its original neighbours.
The logical order and current index therefore still select the failed occurrence;
Play reloads it at the departed song position, following the existing stopped
remote-source retry rule rather than restarting the queue.
Exhausted retries, original streams, unknown durations, ends within 10 seconds
of metadata duration and unsupported servers keep normal end behavior.
Active crossfades are excluded. This metadata heuristic can also retry a real
transcode end when server metadata overstates its duration by more than 10 seconds.

The silent anomaly recorder confirms a suspected near-end replay only while
the position remains below its departure position as well as below 10 seconds.
A transient zero corrected back to the prior timeline before confirmation is
not a replay, including for songs shorter than 10 seconds. This does not add
an expectation or grace period around natural advances or recovery.

Verified recovery after an observed outage re-arms the song's reload allowance
so a later outage does not skip it.
Network wait retries back off from 3 to 24 seconds. The audio handler's network
signal fires when the server answers again or the device reconnects; it is
created once per handler initializer, not per bootstrap attempt. Internet radio
retains its station after a transient source/network error and reconnects
through the queue lane, unless a newer user command superseded it. Stations are
third-party hosts, so radio waits only for device connectivity, never for the
Navidrome server. Android reports Media3's `PlaybackException.errorCode` and,
for a bad HTTP status, the status: connection and timeout failures are
transient; 4xx statuses, missing files, unsupported or malformed content and
decoder failures are permanent. media-kit reports every source failure as code
1, which stays transient. Transient reconnection stops after ten minutes of
failures while the device is online (`NavisPlaybackTimeouts.radioRecovery`):
being offline waits silently without spending it, and only time spent failing
counts. A station that reconnects carries over its failure time until it has
played for a minute (`radioHealthyPlay`), so one that connects and drops again
still stops while one that mostly plays on a flaky network keeps going. A
permanent failure or an exhausted budget stops the station, restores the previous queue paused and shows one
"Radio stream unavailable" notice, since only the user can pick another
station. A new Play during an older
reconciliation re-arms its own recovery after that check finishes. A station
stream that stalls or ends raises no error, so two more triggers feed the same
entry point, `_beginRadioRecovery`: a `completed` event (a live station never
legitimately completes) and a radio stall watchdog (the song watchdog's timer
fields and `remoteStall`; it fires when a playing station shows no position or
buffer progress). Both are dropped while a reconnect is running or waiting for
the network, share the outage's budget, and trace a `radioReconnect` decision.
Play on a station whose player is idle or completed reconnects it; a
stuck-buffering station is left to the watchdog. Verified
reachability also re-arms exhausted personal-radio refills without replacing
recommendation-session
ownership. Automatic recovery records identity-free events in the private
startup timeline and does not publish a playback-failure notice.

### Playback Flow

The handler drives its decks (the active player and the cross-fade deck)
through `NavisPlayer` (`player/data/navis_player.dart`), not a just_audio
`AudioPlayer`. It is the native-playlist-window surface the handler uses:
transport, `setAudioSources`/insert/add/remove/move, `currentIndex`,
`sequence`, loop mode, volume, speed, EQ and ReplayGain, with signatures copied
from just_audio. `LocalNavisPlayer extends AudioPlayer implements NavisPlayer`
is the on-device implementation (ExoPlayer, AVPlayer, media_kit) and adds no
forwarders, so a deck's identity, defaults and position timer are those of the
just_audio player and every `identical()` deck guard compares the same objects
as before. The just_audio value types (`AudioSource`, `ProcessingState`,
`LoopMode`, `PlaybackEvent`, the EQ messages, `IcyMetadata`) are deliberately
kept: ReplayGain maps and `MediaItem` tags are keyed by source identity, and
re-typing them would touch the resolver, media session and most tests. Only the
player object is abstracted, so a second implementation (casting) plugs in
behind the same interface. The handler still owns the `AudioSession` wiring
(audio focus, becoming-noisy), which casting's phase 3 must gate for remote
decks. The loopback-proxy debug members stay on `LocalNavisPlayer`; the handler
reaches them with a `case LocalNavisPlayer` match and treats any other player as
having no proxy. An architecture test scans the handler library (the main file
and every `part of 'navis_audio_handler.dart'`): it forbids naming
`AudioPlayer` there and in `radio_metadata_service.dart`, and requires exactly
one `LocalNavisPlayer(` construction (the static `buildBaseAudioPlayer`, with
`handleInterruptions: false`), ignoring only the `case LocalNavisPlayer(` and
`LocalNavisPlayer() =>` type patterns.

Casting's LAN media server (`castMediaServerProvider`, `CastMediaServerHost`)
owns at most one session that serves the current and next queue entries to one
renderer; the host closes a session on sign-out, account switch, route change or
a 5 s close timeout, and releases the Android Wi-Fi lock exactly once per
session through `CastSessionKeepAlive`. With `NAVIS_CASTING` on,
`castControllerProvider` is `UpnpCastController`: SSDP discovery, an AVTransport
`RemoteTransport` (`UpnpTransport`, one advance reducer fed by GENA and polling)
under `RemoteNavisPlayer`, swapped in through `OutputSwitchingHandler`. Clone
mode exposes it through `/v1/cast/*` diagnostics routes. Details and limits are
in [features/casting.md](features/casting.md).

Rendered casting picks its engine per OS through `RenderCache.render` (the
`RenderFn` seam): `renderTrack` (a second headless libmpv) on Linux and
Windows, `androidRenderTrack` on Android. The Android engine is native
(`NavisRenderAndroid` in the vendored `just_audio`, method channel
`com.navis.just_audio/render`: `MediaExtractor` plus `MediaCodec`, the local
player's `NavisEqualizerProcessor` and Sonic) and writes `<out>.part`, a
canonical 16-bit WAV at the source rate; Dart then runs the same
`canonicalizePcmWav`, `verifyFrames` and rename, maps the engine's codes to
`RenderFailed` (a 96 kHz track fails `rate` and plays as passthrough) and
sends `cancel` when the cache cancels the job. `renderInputOf` also returns
`content:` URIs (SAF downloads), which only that engine opens. The controller
takes a render deadline (`androidRenderDeadline`, 20 s, instead of 8 s) from
`casting_providers.dart`.

Sonos is a specialisation of that UPnP stack, not a second one:
`SonosRendererClient implements RendererClient` and translates the speaker's
queue into the plain current/next URLs the reducer expects, the controller polls
the household topology while casting, and `CastMediaSession.setPeers` admits every
visible member of the group instead of one renderer address. `UpnpTransport` and
the advance reducer are shared untouched.

Schema 123 (`from122To123`, guarded by `_tableExists`/`_columnExists`) adds the
`cast_devices` table (cast device settings and known devices, see
[features/casting.md](features/casting.md)) and
`app_settings.cast_direct_token_note_shown`; both survive sign-out and resets.

Schema 124 (`from123To124`, guarded by `_columnExists`) adds five
`app_settings` layout columns: `now_playing_layout` (classic), `mini_player_style`
(floating), `mini_player_progress` (ring), `desktop_side_panel_open` (false) and
`desktop_side_panel_tab` (queue). There is no backfill: the column default is
the upgrade value, so upgraders get the floating mini player too. They are
written by targeted DAO methods, not `saveSettings` or Looks, and the
repository reads an unknown stored value (from a newer build) as the default.
An older build opening a schema 124 file runs `onUpgrade` with `from > to`: no
step runs and it only lowers `user_version` to its own number, keeping the
columns, whose SQL defaults let its writes succeed. The next open by this build
re-runs `from123To124`, whose `_columnExists` guards keep the stored values.

Schema 125 (`from124To125`, guarded by `_columnExists`) adds
`app_settings.desktop_side_panel_style` (`docked`). There is no backfill: the
column default is the upgrade value, so upgraders keep the docked panel. It is
written by `updateDesktopSidePanelStyle`, not `saveSettings` or Looks, and the
repository reads an unknown stored value (from a newer build) as `docked`. An
older build opening a schema 125 file only lowers `user_version`, keeping the
column (its SQL default lets that build's writes succeed); the next open by
this build re-runs `from124To125`, whose `_columnExists` guard keeps the
stored value.

Schema 127 (`from126To127`, guarded by `_columnExists`) adds
`app_settings.lyrics_mode_style` (`coverStays`; `immersive` is the other value,
unknown values read as `coverStays`). No backfill; a Look key since NPL1. Written
by `updateLyricsModeStyle`; the desktop-only Appearance row (Lyrics Style, under
Now Playing Layout) and the diagnostics `lyricsModeStyle` key are its only
writers.

Schema 129 (`from128To129`, guarded by `_columnExists`) adds
`app_settings.mini_player_art_shape` (`rounded` for new profiles) and, only in
the run that adds the column, copies `now_playing_art_shape` into it, so the
mini player keeps the look it had. A re-run never overwrites a later choice.
It is a Look field (`miniPlayerArtShape`, optional: an older Look without it
leaves the current value alone), written by `updateMiniPlayerArtShape`; the
Appearance › Layout Floating Shape row (Mini Player Shape on the desktop runtime, where it shapes only the separate Mini Player window) and the diagnostics
`miniPlayerArtShape` key are its writers.

Schema 136 (`from135To136`, guarded by `_columnExists`) adds the Modern Now
Playing settings of #1380 to `app_settings`: `now_playing_full_cover` (false),
`now_playing_card_effect` (`shadow`; `NowPlayingCardEffect`, `glow` is the other
value, unknown values read as `shadow`) and `now_playing_push_status_bar`
(false). No backfill. All three are Look keys. Written by
`updateNowPlayingFullCover`, `updateNowPlayingCardEffect` and
`updateNowPlayingPushStatusBar`; the Appearance › Layout rows (Modern layout
and touch shells only; Card Effect only while Full Cover is on) are their
writers, and each row is a Settings search item gated on the layout (Card
Effect on Full Cover). The Modern stack band reads them (see the Modern layout above).

Schema 128 (`from127To128`, guarded by `_columnExists`) adds
`app_settings.now_playing_title_align` (`center`; `start` is the other value,
unknown values read as `center`). No backfill; a Look key since NPL1. Written by
`updateNowPlayingTitleAlign`; the Appearance › Layout Title Alignment row and the
diagnostics `nowPlayingTitleAlign` key are its only writers.

Schema 126 (`from125To126`, guarded by `_columnExists`) adds
`app_settings.cast_key_note_shown` (false), the once-per-install flag for the
"Cast plays with a key on the receiver" note, claimed atomically by
`claimCastKeyNote`. No backfill; it survives sign-out and resets like
`cast_direct_token_note_shown`.

Media info is prefetched: `mediaInfoPrefetchProvider` (listened from `app.dart`)
keeps the current song's row, getSong details (`songServerDetailsProvider`)
and album alive, one request per song, cancelled on skip, deferred
while offline or reconciling, never auto-retried (opening asks again
once). Open it through `showMediaInfo` only. It is one merged sheet (NP-o3):
header (cover, title, artist · album), a "Now playing" block (a Playing on row
that opens the cast picker, only with casting enabled; then a Shortcuts card:
Queue "n of m", Release Date, Speed & Pitch and Rating rows
(`track_info_chip_section.dart`). A tap on Queue, ReplayGain or Speed & Pitch pops the sheet
and opens that Now Playing page through the caller's `openFor` closure
(`trackInfoOpenFor`); Release Date is display-only; the Rating row shows
inline stars (no value text; the rating is in the row's semantics label) whose
tap rates (the same star clears) and a hold on the row opens a larger editor;
stars wrap below the label only when the label does not fit beside them), then a
file block titled Downloaded, Server or Remote file: a hero line of format ·
bit depth · sample rate, a bitrate · source-note line, and Size, Play count
and ReplayGain (track, album) below, then a closed-by-default More Details
expander (year, track and disc number, channels, duration, BPM, genres, comment,
the Original quality of a transcode, MusicBrainz IDs and, for admins, the server
path; empty fields hidden, the whole expander hidden when none remain; long
values span the width and are selectable). Hosts: a root bottom sheet on phones
(`mediaInfoSheet`), an anchored popover (`showNavisModalSheet(anchorContext)`,
body key `desktopMediaInfoDialog`) on desktop and tablets when the caller
passes its anchor (the quality line and the title hold do), and a `Dialog`
on a desktop runtime without an anchor (the Settings row). `onOpenQueue` is a
closure the caller builds from its own live ref; a shortcut row pops the
sheet, then calls it, so nothing touches the sheet's disposed ref (`openFor`
does the same for the shortcut pages). Each file
fact comes from one source: a remote track ignores the server's getSong
answer, a transcode or a download stored at another quality shows the
streamed quality on the detail line, and bit depth shows only for lossless
formats.
Its ReplayGain rows are the file's tags; what ReplayGain applies to the
playing song is the Now Playing ReplayGain page (see ReplayGain above).

**Songs with several artists.** The server's OpenSubsonic `artists` list is
stored with each song (`songs.artists`, schema 145, sync model '60'; null when
the server names none, and names are never split). Song rows and album pages
write every name (`songArtistLine`), and page filters match what the row shows.
Artist pages match the list too, so Featured In includes releases where the
artist is only one of a song's artists. Track Info lists them as chips (more
than nine: eight and Show All); a chip opens that artist. Every Now Playing
layout draws each artist as its own link (`ArtistLinksLine`: as many as fit,
two lines where the layout has the height, else one, then "+N", which opens
Track Info with every artist); a tap opens the artist by id, and an entry
without an id is plain text. Radio keeps its own credit line.

Radio accepts only hosted HTTP(S) stream URLs and keeps them in handler memory,
never `MediaItem.extras`. AzuraCast polling is derived only from `/listen/` or
`/hls/` stream paths; station homepages do not create polling endpoints.

1. User taps album/track → `QueueController.replace()`
2. Queue controller calls `NavisAudioHandler.replaceQueue()`
3. Audio handler resolves sources via `PlaybackSourceResolver`
4. Source resolver checks: completed permanent download → eligible rolling cache
   → stream. Permanent downloads always win regardless of streaming quality,
   Cached First, or network settings. Rolling entries retain profile matching
   unless Cached First, cellular cache preference, or offline playback applies.
   Successful rolling-source resolution refreshes its LRU access timestamp.
   Permanent-source resolution leaves the cache row unchanged: downloads are
   excluded from LRU eviction, and touching them during large queue fills would
   repeatedly invalidate the Downloads queries and reorder their results.
5. Audio handler updates structural state through `playbackSnapshotProvider`
   plus lightweight timeline updates through `positionStream` and the
   track-keyed `bufferStateStream`
6. UI reacts to structural snapshots without rebuilding for routine position
   or buffer ticks; timeline widgets subscribe to the lightweight streams

`playbackSnapshotProvider` attaches its live broadcast subscription before
seeding the current snapshot, using the same `Stream.multi` ownership pattern
as the buffer-state provider, so no snapshot is lost between the seed and the
subscription.

Phone Now Playing reads the live `playerStateProvider`. The app shell watches
a deduped `_ShellPlayback` selection that ignores seek settlement, positions
and queue contents, so it must not hand its `playback` down: an
`overrideWithValue(playback)` scope around Now Playing (stale since queue
paging added the dedupe) froze the seek bar on every seek target, and with
Repeat One for good. Seek bars read their position through
`watchDisplayedPlaybackPosition` (`playback_seek_bar_style.dart`), which
watches the position stream and `pendingSeekPosition` on every build, so a
skipped `??` branch cannot drop the stream subscription. Shell and seek bar
widget tests cover both.

`NavisAudioHandler` keeps its fields, public API and audio-service overrides in
`navis_audio_handler.dart`. Private helpers are grouped in part files using
private extensions on the handler within the same library:

| Concern | Part file |
|---|---|
| Crossfade decks | `navis_audio_handler_crossfade.dart` |
| Android Auto loading and browse refresh | `navis_audio_handler_android_auto.dart` |
| Persistence and restore | `navis_audio_handler_persistence.dart` |
| Released queue window | `navis_audio_handler_queue_window.dart` |
| Queue loading and source preparation | `navis_audio_handler_queue_loading.dart` |
| Queue edits and identity aliases | `navis_audio_handler_queue_editing.dart` |
| Transport and navigation | `navis_audio_handler_navigation.dart` |
| Seek and stall recovery | `navis_audio_handler_recovery.dart` |
| Rolling-cache observation and sidecar activity | `navis_audio_handler_cache.dart` |
| Radio metadata setup and mix dispatch | `navis_audio_handler_radio.dart` |
| Startup and native queue diagnostics | `navis_audio_handler_diagnostics.dart` |
| Media-session state, listeners and sound application | `navis_audio_handler_media_session.dart` |

Helpers that directly reference class static members remain in the class, as do
source-guarded player construction and initialization. Subscription cleanup
also stays in the class so the analyzer can track cancellation of its fields.

`StreamingQuality` belongs to the player domain. The composition root selects
the active profile and injects it into the source resolver; the resolver does
not import application providers for the value type.

Artist Play, Shuffle, and Add to Queue share `ArtistPlaybackController` and
`ArtistPlaybackResolver`. A transactional DAO snapshot applies the same primary
and Featured In release membership as the artist page, then selects all tracks
by album ID, including remote editions and directly credited loose tracks.
Artist metadata is refreshed through the existing targeted sync lane; only
incomplete albums request track hydration. Artist metadata refresh preserves
completed album track snapshots, including provisional remote albums. A larger
advertised track count reopens a previously complete album; mixed local/external
responses may validly contain more rows than the local count. Invalid
artist identities, duplicate release IDs, and underfilled advertised release
lists produce a partial result without replacing stored metadata.

An artist action publishes the first transactional local snapshot immediately;
known playable tracks start through the handler's existing two-phase load before
metadata hydration finishes. With no local tracks, the first available album
starts playback as soon as its target completes. Missing local releases are
hydrated first, then artist metadata is refreshed and newly advertised or enlarged
releases are hydrated. Each snapshot admits only new song IDs in a batch, so
background filling never replaces or restarts an already started queue. The
artist page shows compact progress and an optional stop-loading button; menus
close normally, navigation and playback controls remain available, and no
preparation or failure modal appears. Identical in-flight submissions coalesce;
a different artist or action starts a new selection.

The controller reserves the queue selection generation and rejects late work
after another selection, queue clear, recommendation/radio activation, session
change, or cancellation. Stopping loading preserves playback and stops further
admissions; already admitted native work and shared sync work may finish. Empty
results cannot clear the queue. Offline selection verifies permanent/rolling
cached audio through the storage locator abstraction; online remote tracks retain
direct streaming. A failed starting source advances to the next known track.
Identified tracks omitted by preparation stay in `retainedArtistQueueProvider`
as grey removable rows in both queue views, separate from native playable
indexes. These retained rows last for the current session and clear on queue
replacement/clear, radio, or account changes. Unresolved releases with no track
identities cannot create queue rows. Songs the handler drops after accepting
them (a deferred song that cannot be prepared when released, a move into the
window that fails, a rebuild that cannot prepare a song) are published on
`NavisPlaybackHandler.droppedSongsStream` as `QueueSongsDropped`;
`artistQueueDropRetentionProvider`, kept alive by the app shell with a direct
stream subscription, adds those that belong to the artist queue still in the
player to the same retained rows.

Play orders known releases chronologically and tracks by disc then track. Newly
loaded tracks join the upcoming queue in that order while keeping the current
song and played prefix in place: each admit is one `insertQueueRuns` edit with
one contiguous run per release. Shuffle randomizes available tracks and merges
each new batch at random upcoming positions with one `mergeIntoUpcoming` edit,
without restarting the current song. The current song and the next two keep
their place. Once part of the queue is deferred (see Released queue window),
every song the player holds keeps its place too and new songs are merged among
the deferred ones in Dart only, so an admit makes no native call and never
races a crossfade deck; before that, the rest of the upcoming queue is merged
in Dart after one native range removal. Either way an admit costs O(1) native
operations however many songs it carries (per-song moves made a remote-heavy
artist's Shuffle quadratic and flooded the media session). After a hydrated release, the resolver re-reads
only that album (`getArtistPlaybackAlbum`) instead of the whole catalogue.
Once a user edits the queue, filling preserves that order and appends subsequent
batches. Removed song IDs are not reintroduced by later snapshots. Artist Add to
Queue uses the same incremental batches and preserves every existing occurrence;
ordering applies only to the new suffix. Native append prepares sources
independently and continues past an unavailable source or failed insertion,
then persists successful entries. Upcoming reorders also persist through the
native handler without resetting playback position.
These whole-artist actions disable Match Flow expansion to preserve the selected set
and remote source identities.

Android Auto artist playback still uses its separate local-only album traversal;
sharing this preparation policy and an appropriate car failure surface is a
follow-up, outside this phone/desktop change.

Equalizer state lives in `equalizerProvider` / `EqController`, with a dedicated
`EqRepository` and v85 `eq_presets` / singleton `eq_state` storage. The singleton
atomically persists selection, current curve, and per-preset/per-mode workspaces.
Saved presets, drafts, temporary previews, and applied audio state are separate;
master bypass does not mark a preset modified. The graph editor owns only selection
and temporary text input. Identity-bound graph sessions publish immediate working
curves, coalesce native previews, checkpoint at most every 250 ms, and flush the
final atomic workspace on release or backgrounding. Numeric previews become a
persistent draft only on Done; cancel restores the previous curve. One gesture is
one Undo step. Graph geometry maps authored parameters independently of headroom
and resolves overlapping pointer targets; import previews reuse its renderer.
`EqualizerScreen` composes presentation-only pieces — `EqGraphEditor` with its
`EqGraphPainter`, `EqBandInspector`, `EqNumberEditor`, and `EqEditorTopBar` — and
chooses stacked or side-by-side layouts from `AdaptiveContext` and constraints;
none of them own persistent state or issue native commands directly. The root
hydrates EQ before audio creation; general settings saves omit its fields.
The handler applies typed configurations to both decks and reports desired
versus applied status. Android uses the vendored just_audio Media3 PCM processor;
Linux's and Windows' tracked media-kit adapter owns a combined EQ/tempo chain
(both on pinned LGPL libmpv; see [release-windows.md](release/release-windows.md#bundled-libmpv)
and [release-linux.md](release/release-linux.md#bundled-lgpl-libmpv)).
Windows uses the Navis mingw-w64 cross-build under `tool/libmpv/`, with
static media dependencies and captured corresponding sources, WASAPI output,
and Schannel TLS. Its DLL imports only Windows system libraries; the vendored
plugin downloads the verified archive from the sole per-build R2 URL.
Linux startup uses `bootstrap/bundled_libmpv.dart` to select
`lib/libmpv.so.2` beside the resolved executable when present, otherwise it
leaves media_kit system lookup in place. CMake bundles the verified x86_64 pin
by default; `NAVIS_BUNDLE_LIBMPV=OFF` supports system-mpv development builds.
macOS bundles a Navis-built, audio-only LGPL libmpv (`tool/libmpv/build_macos_lgpl.sh`:
universal arm64 + x86_64, deployment target 12.0, the same mpv and FFmpeg commits
as Linux and Windows, FFmpeg's `volume`, `biquad` and `equalizer` filters,
SecureTransport TLS, CoreAudio output, system libraries only) through the vendored
`third_party/media_kit_libs_macos_audio`. Its podspec runs
`macos/fetch_libmpv.sh` on `pod install`, which takes a verified cached archive,
then `NAVIS_LIBMPV_MACOS_ARCHIVE`, then the per-build R2 URL, and fails unless
the archive's SHA-256 equals the pin (there is no upstream fallback). A podspec
build phase runs `fetch_libmpv.sh --check` (offline) before every compile and
fails the build when the extracted `Mpv.xcframework`'s stamp does not match the
pin, so a stale `macos/Pods` cannot keep an old libmpv; see
[release-macos.md](release/release-macos.md#bundled-libmpv). Debug macOS builds
skip media_kit and use just_audio's AVFoundation player unless
`NAVIS_ENABLE_MEDIA_KIT_DEBUG=true`, so they have no equalizer or Fast Seeking.
`navisEqualizerSupported()` decides availability for both the controller and the
handler; unsupported backends disable the entry. Modes, exact preset semantics, AutoEQ provenance,
headroom, migration, and validation limits are maintained in
[equalizer.md](features/equalizer.md).

Speed and pitch share a long-lived `playbackAdjustmentsProvider` controller.
Speed is stored and displayed as a multiplier (`1.00×`); independent pitch uses
signed semitones. `PlaybackAdjustments` owns `lockPitchToSpeed` and derives the
effective pitch centrally: locked engine pitch equals speed exactly, while the
readout is `12 × log₂(speed)` rounded to two decimals. Unlocking captures the
full-precision derived semitone value, preserving the sound. Speed-only reset
retains lock; combined reset applies the immutable built-in preset shown as
Normal (stored id `none`: 1×, zero pitch, lock off); new presets cannot use the
names None or Normal. The lock is labelled "Pitch Lock" ("Match pitch to speed.").
Radio always plays at 1× and original pitch: `_applyAdjustmentsToPlayer` in the
audio handler writes neutral values to the players while a station is active,
and `_syncPlayerAdjustments` re-applies the saved values (kept in
`_appliedAdjustments`) when entering or leaving radio. Radio controls show the
EQ button but no Speed button.

Player quick panels share `showQuickPanel`/`QuickPanelScaffold`
(`common_widgets/quick_panel.dart`): a pinned title with a live summary, an
optional header control, a scrolling body with edge fades that appear only
where more content lies, and an optional pinned footer. Desktop runtimes host it
in `showDesktopAnchoredPopover`, which grows from the anchor, draws a tail at it,
and lets the transparent barrier swallow the next click so pressing the same
button again closes the panel. A popover also closes itself once its anchor
leaves the tree (a closed stage never leaves one behind). Touch layouts use a content-sized bottom sheet
capped at 88% of the screen; because sheets extend behind Android's navigation
bar, the last pinned row adds the live bottom padding (3-button, gesture or
none) plus any keyboard inset.

`showPlaybackAdjustmentQuickPanel` (`playback_quick_actions.dart`) puts the same
`PlaybackAdjustmentPanel` used in Playback Settings into that shell, with its own
header and combined reset moved to the pinned header and footer. Entry points are
`PlaybackSpeedQuickButton` beside Repeat in the Now Playing transport and desktop
player bar, the Speed & Pitch row of the Now Playing settings sheet/panel, and the
compact desktop Mini Player menu. The button shows the multiplier when speed is
not 1× and tints its icon for pitch-only changes. Both quick buttons share
`quickActionGlyphSlot`, so the transport row is symmetric and Play stays exactly
centred; backends without EQ keep an invisible same-size slot. Compact rows
narrower than 360 logical pixels switch to dense slots with no gaps, drop the
quick buttons only below 312 (440 non-compact; the compact row needs 312 with
both, so portrait phones 344–359 dp wide, whose row is the width minus 48, no
longer overflow with them shown), and yield to the desktop volume
slider; the desktop bar drops EQ first below its compact breakpoint.
The transport is symmetric around Play on every platform: Equalizer, Instant
Mix (or Same Vibes, via `togglePreferredMixMode`), Previous | Play | Next,
Repeat, Speed. Shuffle reorders the queue, so it lives in the queue header
(`QueueShuffleToggle` in `features/player/presentation/queue_shuffle_controls.dart`).
While shuffle is on, `QueueShuffleBadge` marks the phone and desktop Queue
buttons, and their accessible labels read "Queue, shuffle on". The compact
Mini Player keeps Shuffle in its More menu. The phone Now Playing action row
is Cast (when casting is on), Queue, Like, Lyrics and Settings.
Configurable desktop shortcuts (default Ctrl/Cmd+`.`, `,` and `0`; Cmd+`-` for slower on macOS) step speed by
0.10 or reset it through `nudgePlaybackSpeed`, preserving pitch settings, and
confirm with an app notice.

`EqualizerQuickButton` sits beside Instant Mix in both the Now Playing
transport and the desktop bar, and is hidden when `eqCapabilitiesProvider` is unsupported. It opens
`showEqualizerQuickPanel`, a mini equalizer built from `EqQuickControls`
(`features/equalizer/presentation/eq_quick_panel.dart`): the on/off switch in the
header, a read-only `EqGraphEditor` response (176 px in the panel, 136 px
inline, fitted to at least ±12 dB so gentle curves stay visible, dimmed while
off) that opens the full page, and a full-width "Preset: Flat ▾" `NavisMenuPicker` pill ordered Custom (only
with a draft or while selected), your presets (imports marked with headphones),
then built-ins; its menu scrolls, so any number of AutoEQ profiles stays
compact. Choosing an entry selects it with
`selectPreset(enable: true)`, so picking a sound also turns the EQ on; drafts are
kept exactly as on the full page. The Now Playing settings sheet and the wide
settings panel show the same controls inline as `EqQuickCard` in a "Sound"
section, but only while the transport row has no EQ and Speed buttons
(`_TransportControls` reports this through `quickActionsShown`, so the sheet
never repeats buttons that sit right above it); unsupported backends keep the
disabled `EqualizerEntry` explanation in that section. Settings › Playback has
no Equalizer entry; Settings › Equalizer is the only one. The settings sheet is a modal bottom
sheet that sizes to its content (capped at 92% of the screen height, scrolling
beyond that, theme width cap kept) and returns a follow-up action, so Speed & Pitch or
the Equalizer page opens only after it has closed.

`NavService.openEqualizer` records whether Now Playing was expanded or Mini
Player active and restores that when the pushed page is popped back to the same
location (not when the person navigates elsewhere). Mini Player first returns to
the full view because `/settings/equalizer` lives in the Settings branch; when
it cannot, the page is pushed over Mini Player. `NavService.closeEqualizer`
flushes edits and pops (Settings when there is no history); the desktop back
arrow and the selected "Close Equalizer" state of `EqualizerQuickButton` (shown
while `GoRouter.state` is on the page) both use it.

Existing precise settings and presets stay exact until that
control is edited; approximation markers distinguish them from the hundredth grid.
New input uses integer hundredths: rulers/arrows/accessibility actions step 0.01,
Shift+Arrow and speed buttons step 0.10, independent pitch buttons step one
semitone; holding a − or + button repeats every 120 ms and persists once on
release. Speed quick-pick chips (0.6×, 0.8×, 1×, 1.2× and 1.4×, filtered by the
backend range) select values in one tap. The chips sit in equal-width slots, so
1× stays centred. Large text falls back to a centred wrap. Presets use the shared, data-driven `PresetPicker`
(`common_widgets/preset_picker.dart`): a full-width `NavisMenuPicker` pill ("Preset: Alpha ▾") over `PresetPickerEntry`
values (Custom while `selectedId` is null and no `updateId` names an origin,
else "{origin}*"; Normal, then saved presets; unsupported ones disabled with a
tooltip) and a ⋮ menu to save as new, rename or delete (with
confirmation) the current or originating preset (`updateId` and `manageId`).
While edited and the origin is available, the row reads picker, ✕, Save, ⋮
(`presetEditedButtons`, shared with the Looks pill). ✕ discards: it
re-applies `updateId` through `onDiscard` after a "Discard changes?"
confirmation, and Save overwrites that origin through `onUpdate`. Where the
row is tight (`PresetPicker` measures the Save label at the current text size
and keeps the picker at least 144 dp) Save becomes a check icon with a "Save"
tooltip (`presetEditedButtons(iconSave: true)`). A long selected name wraps up to three lines instead of being
truncated. Speed & Pitch persists the origin in the existing
`selected_playback_preset_id` column even while the values are Custom (the
Looks convention): on load it is the origin when its values differ, and
editing back to its values selects it again. `PresetPickerLabels` carries every string, and the
async callbacks (`onSelect`, `onSaveNew`, `onUpdate`, `onRename`, `onDelete`)
own persistence; `onSaveNew` and `onRename` return the error shown inline in
the name dialog. The panel supplies the Speed and Pitch wording and
`PlaybackAdjustmentController` calls. Each preset's icon (and the Custom
entry's) shows what its values do: the gauge mirrored to point left when
slower, the plain gauge when faster or unchanged, and a music note when only
pitch changes; Normal keeps its reset icon. Its `TextEntryDialog` also serves exact
entry, which allows two decimals and decimal commas, validated inline.

Rulers move continuously under a fixed marker with ticks at 0.01 and labels at
0.10 (eight logical pixels per minor tick). They sit flat on the panel with no
fill, glow or outline; a `primary` outline appears only as the keyboard focus
ring, and outer 15% fades show the scale continues. Accent is reserved for the
plain 2 px marker and the neutral line (1.00× speed, 0 semitones), which rises
above the other ticks as a detent mark; range endpoints keep a long tick in the
base color. Tick labels and the value readouts use tabular figures so they do
not shift while dragging. Release settles onto the
nearest supported tick over 140 ms with ease-out motion; the animation never
writes to the engine. Values chosen elsewhere (chips, presets, reset, the − and +
buttons, or pitch following speed) cancel any gesture and glide to the new value.
The glide eases in and out over 160–480 ms, scaled to distance, and ticks for each
line it crosses as a drag would. A read-only (locked) ruler glides silently.
Reduced motion jumps immediately. Drag accumulators clamp at
finite bounds so reversing at an endpoint responds immediately. While dragging,
`rulerTickFeedback` reports the strongest ruler line crossed per update: every
0.01 line gives a selection click (throttled to one per 12 ms of pointer time),
0.10 lines a light impact and the neutral value a medium impact; release
settling and keyboard steps stay silent, and the platform touch-feedback setting
applies. A whole-step ruler (`snapStep`, the colour rulers) uses
`snapTickFeedback` instead: a selection click on each line, one every 8 px
(same 12 ms throttle) and drawn as small ticks, a light impact exactly when the
rounded step changes, which is when the preview colour changes, and a medium
impact when that step is the reset value (0); crossing the zero line itself
stays a click. The − and + buttons sit at the ends of the ruler they move, in a row
kept left-to-right because the scale always puts lower values on the left.
Speed has no separate Reset (its 1× chip does that); Pitch shows Reset beside
its heading only while it differs from 0 semitones. Endpoint feedback and the
available bounds appear only once a limit is reached, explaining the disabled
button. With Pitch Lock on, the pitch heading shows a link icon ("Follows playback speed" as tooltip and label), the ruler is read-only at full contrast (`AdjustmentRuler.readOnly`) and still glides with speed, and the inert − and + buttons and Reset are hidden; invisible stand-ins keep the pitch ruler as wide as the speed ruler. Unsupported
backends hide the pitch control and lock and show a single availability note.

Capabilities follow the initialized backend, including debug macOS and fallback.
Android Media3 limits speed/pitch factors to 0.1–8. Desktop media-kit uses mpv
pitch (0.01–100) and scaletempo speed/pitch ratio (minimum 0.01). Selectable
ranges account for the other value and lock mode, rounding finite ends inward
onto hundredths while retaining genuinely unbounded ends. Invalid pairs are
rejected before native setters. Unsupported linked presets remain saved and
visibly unavailable. Restoration retains supported speed with unchanged pitch
and a notice; it does not rewrite presets.

The controller coalesces previews, serializes application and database writes,
and flushes on interaction completion and panel dismissal. Handler confirmed
adjustments streams (including platform wrappers) propagate outside/OS speed
changes into shared state and persistence without replaying setters or overwriting
newer previews. Legacy direct speed setters read the latest pair inside the
handler lane. Both decks, recreation, source recovery and swaps preserve the
pair and lock mode. Native failure rolls both values back; storage failure remains
visible and retryable. Queue clearing does not reset adjustments.

A Playback settings page that stays open (two-pane, or a tab left behind) shows
any newer stored row while its form is clean, so setup's choices are not written
over by the next switch; a pending edit or save wins.

General settings saves omit controller-owned fields, preventing stale autosaves
from overwriting adjustments. Schema v82 introduced pitch, user preset JSON and
selected identity; the stepwise v82→83 migration adds lock defaulting to false.
Older JSON without the flag remains independent and preserves exact values.
Presets retain lock mode and use unique names ignoring case; None is reserved,
immutable and derived in code. Manual edits become Custom with an originating
preset for explicit Update. Deletion keeps the sound; settings reset retains
user presets.

The vendored media-kit adapter verifies the actual mpv pitch and filter scale
because upstream setter errors are logged rather than thrown. Verification failure
propagates to the handler's paired rollback and the UI. The existing progressive
stream force-seekable customization and the disabled ytdl hook (see direct
HTTPS playback below) remain in place.

Desktop volume follows a parallel local-settings path:

1. Audio bootstrap hydrates current and last-audible volume from
   `app_settings`.
2. `PlaybackVolumeController` initializes the handler before queue restoration.
3. Slider changes apply immediately and persist after a short coalescing delay;
   drag completion and mute changes flush deterministically.
4. The next desktop launch restores the exact level, including zero, while
   mobile starts at 100%: `hydrate` and persistence are desktop-only, so a saved
   `app_settings` volume below 1.0 is never applied on Android or iOS. Mobile
   has no in-app volume control (system volume, buttons and per-app volume
   only): the Now Playing settings sheet shows its volume row only when
   `resolveAdaptiveContextFor(context).desktopRuntime` is true, and the
   transport and mini-player volume controls are desktop-only. Crossfade,
   ReplayGain and ducking scale relative to that 1.0 user volume.

   ReplayGain (`replayGainLevels`, `navis_playback_rules.dart`) splits a
   song's level into a cut (`cutDb`, 0 or less) and a boost (`boostDb`, 0 or
   more). Track and album gain fall back to each other; a gain beyond +-24 dB is
   garbage and counts as untagged, and a known peak limits the result. The
   loudness preset sets an offset (`replayGainOffsetDb`) from the -18 LUFS
   ReplayGain reference: Quiet 0 (-18 LUFS), Normal +4 (-14, the default), Loud
   +7 (-11) and Custom the stored pre-amp clamped to -6..+8 dB. Selecting Custom
   in Settings seeds the slider from the offset in effect at that moment (Normal
   gives +4), so the old stored value is not offered back. The targets assume RG
   2.0 tags (-18 LUFS); RG 1 tags (89 dB) land about 4 dB louder. The dB is the
   song's gain plus that offset. The cut is that capped at 0 dB. The boost is
   its positive part, only for a song with both a gain and a valid peak (so
   never an untagged song, whatever the offset), stopping 1 dB under the peak
   ceiling `-20*log10(peak)` (a lossy copy can overshoot the tagged peak) and at
   12 dB (`replayGainMaxBoostDb`). A limiter follows on Loud: while
   `replayGainLimiting` (the platform's `replayGainLimiterSupported` and an
   offset above Normal's +4) the boost may instead reach the full gain, at most
   `replayGainMaxLimitDb` (6 dB) past the peak ceiling, and the limiter holds
   the samples to -1 dBFS. Normal and Quiet never go past the ceiling. A
   platform that cannot boost (`replayGainBoostSupported` false) always has
   boost 0; one that boosts but has no confirmed limiter (an old libmpv, the
   probe says so) keeps the peak ceiling, so Loud is only as loud as the peaks
   allow. The invariant every stage relies on: it never applies more than a
   song's own level to that song's samples, so a timing error can only
   under-boost; the limiter only ever reduces.

   **In-pipeline design (#392).** Where the backend has a stage in its audio
   path (`replayGainInPipeline`, `navisReplayGainInPipeline`), ReplayGain, cut
   and boost together, is applied there, at the sample where each song starts,
   and the player volume is only user volume x ducking x cross-fade ramp
   (`_baseVolumeFor`, `_replayGainVolumeFor`). One signed dB per queue entry
   (`ReplayGainDecision.db`) travels with the source:
   `IndexedAudioSource.replayGainDb`, filled by `_withReplayGain` wherever the
   handler builds a source (queue load, insert, recovery, cross-fade deck
   load), is in the `load`/`insert` message
   (`UriAudioSourceMessage.replayGainDb`, the clipping child included), so the
   first song and a never-played deck need no earlier map. Later changes are
   `AudioPlayer.setReplayGainLevels({bySource, live})` pushes
   (`SetReplayGainLevelsRequest`: `byId` by just_audio source id, a clipping
   source by its child's id and URI, `byUri` by URI; an identical non-live
   request is skipped; a backend that does not know it ignores it).
   `_applyReplayGainBoost` makes that push on every deck
   (`_sendReplayGainLevelsTo`, `_pushReplayGainLevels`), re-pushed on a loop or
   shuffle change (Smart wrap neighbours), on index events and after queue
   edits (`navis_audio_handler_media_session.dart`, `_queue_editing.dart`;
   `AudioPlayer._broadcastSequence` clears the skip memo, since stamped sources
   change what native holds). Only a settings change (`applyRuntimeSettings`)
   pushes `live`: the heard entry's level is frozen at its start and only that
   moves it mid-song. A live change held back during a cross-fade or load
   (`_replayGainLivePending`) goes out live with the next push; a tag refresh
   never does.

   - Desktop mpv (Linux, Windows, macOS): `MediaKitPlayer._applyAudio` composes `af`
     as `@navis_rg:lavfi=[volume=<dB>dB:precision=float],@navis_tempo...,
     @navis_eq...` (`EqualizerChain.withReplayGain`), the float volume filter
     first so a boost cannot clip before the output converts. Speed, pitch and
     EQ edits always go through that composer (also with the EQ pipeline off),
     because media_kit's own setters write `af` themselves and would drop the
     stage. The `on_load` hook (`configureReplayGainFilter`) writes the
     entering file's whole chain synchronously from `ReplayGainLevels` (a
     lookup by `replayGainBoostKey`, unknown key 0 dB), so a file starts at its
     own level after a natural join, a jump or a seek. A `live` push sends
     `af-command navis_rg volume <dB>dB volume` (a gapless step) and then writes
     `af` with the new value, since mpv rebuilds the chain from `af` on any
     seek; a failed `af-command` is logged and the `af` write still lands.
   - Android: `NavisEqualizerProcessor` multiplies each frame by the gain of
     the queue entry its samples belong to (`EqualizerDsp.GainRamp`, 20 ms
     ramps, cuts allowed, +12 dB max) after the EQ bank and before the 16-bit
     (or, for float input, full-scale) clamp, so it works with the EQ off and on. `NavisAudioRenderer` reads the
     entry's source-id tag in `onStreamChanged` and marks the sample boundary in
     `onOutputStreamOffsetUsChanged`; the key becomes current at the first
     flush after that event (at once if no input is queued), and a flush with no new key (a seek) keeps the
     frozen gain. An unknown or untagged key plays at 0 dB. Samples that hit the
     clamp while boosting are counted. `replayGainInPipeline` follows the EQ
     processor (`_equalizerPipelineEnabled`, set by every player build, so both
     decks agree). The status reports the stage (`replayGainBoost`:
     `currentKey`, `appliedDb`, `clipSamples`), read from the processor when
     asked, not polled. Rolling-cache sources carry no tag, so a song is found
     by the id in its stream URL (`_mediaItemOfSource`).
   - iOS (I24, I26): in-pipeline while the equalizer tap is installed
     (`navisReplayGainInPipeline(iosTap:)` and `navisReplayGainBoostSupported(iosTap:)`,
     both true while `_equalizerPipelineEnabled`). The cut is the volume of each
     item's own audio mix: `AVMutableAudioMixInputParameters setVolume:atTime:` at time
     zero, on the same mix object that names the shared tap (`NavisEqualizer.m`
     `mixFor`), so it starts with the item's first sample and `AVPlayer.volume` stays
     user volume x ducking x ramp. The dB is stamped on the source
     (`UriAudioSource.replayGainDb`, from the load and insert messages; a clip's child
     carries it) and the mix is made in the same run-loop turn as the item's insert
     (`attachEqualizerToQueueKeeping:`, `attachToItem:volume:`) with
     `navis_replaygain_cut_linear` (`NavisBoost.c`: the cut half of the dB, never above 1, floor
     -60 dB, unstamped or radio is 1). A later change is `setReplayGainLevels` (native
     `AudioPlayer.m`, on the main thread): it updates the stamps by source id and then
     `setVolume:forItem:` gives each queued item a new mix object (same tap and track)
     when its value moved; the playing item is skipped unless the push is `live` (a
     settings change), and a rebuild that keeps the playing item never re-assigns it. An
     item removed and re-inserted (skip back, reorder) gets its current value the same
     way. If the tap cannot be created the item still gets a mix with no tap
     (`NavisEqItemVolumeOnly`) so the cut works and a later change is a re-assign; it is
     never retried. A file whose audio track is not track 1 plays without the mix (no
     cut, EQ or boost: an existing limit, reported in the state). The state reports the
     cut that was assigned to the current and the next queued item
     (`replayGainCutDb`, `replayGainNextCutDb`; status `replayGainBoost.cutDb` and
     `nextCutDb`), read from the item records. Both cross-fade decks have their own tap
     and records, so each deck's items carry their own cut and the ramps never
     multiply it. The boost sends the same Smart pair as the cut (it reads the pair
     last pushed). The tap boosts per file: `AVPlayer.volume` stops at 1.0, so the boost is a
     gain step (`NavisBoost.c`, a 20 ms linear ramp per format slot) on the output of
     pitch and EQ in the shared tap, working with the EQ off and on. A song never gets
     both. Dart sends a per-URI map
     (`AudioPlayer.setReplayGainBoost`, `SetReplayGainBoostRequest.byUri` and
     `durationMsByUri`, no lower-before-command) and the timing is native, on the main thread
     (`AudioPlayer.m`, `navis_boost_decide`): native knows the real next item and
     changes the queue in the same run-loop turn, so there is no Dart round trip to
     race. In the last 3 s of a song (the
     same window, read from the item's position and duration, with the speed) the
     target is the lower of the two songs' and a guarded song is latched until the next
     song event; a 250 ms observer moves it in and out of the window, only while the
     map has a positive value. A drop applies at once; a rise waits 500 ms after the
     last command that moves the song (a seek or skip, a load, a queue edit that
     changes the playing item) and a newer one cancels the pending rise. A natural
     gapless `currentItem` change holds nothing (`navis_boost_note_current_item`, #888):
     the tap rendered past the old song's end before it. A seek or
     load stores the destination's value before the flush, and the first block after a
     flush or a new pipeline snaps to the target (no ramp). The render thread reads one
     lock-free atomic gain per block; it does no `pow`, locking or Objective-C. The tap
     has a zero-latency look-ahead peak limiter (-1 dBFS) that is armed only
     for a block whose gain is above 1, so a boost past the peak ceiling (Loud)
     is held under it; samples beyond full scale after the gain are also
     counted (`boostClipSamples`, 0 for tagged songs on Normal because of the
     1 dB margin) and gain reduction in `limitedFrames`. Status
     (`replayGainBoost`, and `boostRequestedDb`, `boostAppliedDb`, `boostGuarded`,
     `boostClipSamples` in `/v1/equalizer` `application`) is read back from the tap.
     A song's head can be under-boosted for about 0.5 s after a skip, seek, load or edit,
     and for the tap's render lead after a gapless join (#896); its tail is never over-boosted. Details are in the I24 ReplayGain boost plan.
   - Fallback: with no stage (Android or iOS after
     `_rebuildPlayerWithoutEqualizer`, so iOS without a tap) nothing is stamped or pushed, boost is
     unsupported and the Dart cut applies through `setVolume` (late by the IPC
     time; ExoPlayer and AVPlayer volume is linear, `10^(dB/20)`). During a queue replacement the cut is written as
     soon as the selected source is in the player (`_loadingSourceInPlayer`, in
     `_restoreActivePlayerVolume` and `_applyReplayGainVolume`), not at the
     commit; before that the old song may still be audible and nothing
     song-scoped is written. The source is in the player once the apply
     returned (`_loadedSourceApplied`) or, for a manual skip that lands by
     seeking and never applies, once the player's current entry holds the
     loading song and is not the entry that played when the load began
     (`_loadStartSource`: the same song id on the old entry, as in a
     replacement starting on the playing song, does not count). Smart reads the incoming play order then
     (`_loadingPlayOrder`), since `_queueItems` holds only the start song.
     The older per-URI boost message
     (`AudioPlayer.setReplayGainBoost`, `byUri`) is kept for a backend that
     boosts per file but has no in-pipeline stage; the iOS tap still uses it for the boost.

   Smart picks its album or track gain from the play-order neighbours and is
   frozen per heard song (below). A push, and a source stamped for a list that
   is not `_queueItems` yet (a replace's start song, an insert, a released
   tail, which pass their incoming play order to `_withReplayGain`), records the
   Smart pair it used against that queue entry's source object
   (`_pushedSmartNeighbours`, an `Expando`), so a song queued twice has one
   record per copy. A non-live push leaves the heard entry's record alone,
   since native froze it. The song's start freezes the pair recorded for the
   heard entry instead of re-reading the queue, so the display equals what
   native holds for that copy. A stamp without a play order (a queue fill
   still in progress) is corrected by the push that follows the fill.
   The iOS per-file boost map reads each entry's own neighbours the same
   way, so a song queued twice can have two boosts.

   A song with no usable gain
   (untagged, a remote copy) takes the untagged level: the user's fixed value
   (`replayGainUntaggedDb`, -15..0 dB in 0.1 dB steps, set on the pitch/speed
   `AdjustmentRuler` counting in tens of dB so a click is 0.1 dB and a labelled
   tick a whole dB; the steppers move 1 dB) or Automatic, the median track gain of
   the library from `LibraryDao.trackGainMedian` (-8 dB while fewer than 20
   songs are tagged), cached in `replayGainAutoUntaggedDbProvider` and
   recomputed when a sync publishes or finishes. `_replayGainVolumeFor`
   converts dB to a player volume only in the fallback above. Radio stays at the
   user volume. New profiles start in Smart mode; stored modes are never rewritten.
   The row-creation value, `resetPlaybackDefaults`, `AppSettingsModel` and
   `PlaybackRuntimeSettings.defaults()` say 'smart'; the Drift column default
   stays 'track' so there is no schema change.

   Smart (`resolveReplayGainMode`, `replayGainDecision`) plays album gain when
   the song before or after it in play order has the same non-null `albumId`,
   and track gain otherwise (the usual track/album fallbacks and the untagged
   level still apply). Navis owns shuffle, so the materialised queue
   `_queueItems` is the play order and the neighbours are its adjacent items
   (with repeat-all and nothing deferred the order wraps, last to first; the
   released window always keeps the neighbours materialised). The
   neighbour album ids are frozen per song in `_smartNeighbours` the first
   time `_replayGainVolumeFor` sees the song, so ducking, cross-fade ramps,
   shuffle toggles and queue edits never change the level mid-song. An entry
   is dropped when another song starts (`_applyReplayGainVolume`), on every
   navigation including a jump to another copy of the playing song
   (`_applyNavigationDecision`), when the queue is replaced or cleared
   (`_clearDeferredTail`) and when the ReplayGain mode changes
   (`applyRuntimeSettings`; loudness, Custom offset and untagged-level changes
   keep it);
   nothing is frozen while a queue load settles, and the diagnostics read
   never freezes. An empty album id counts as none. The cross-fade incoming song resolves
   with its own neighbours. `NavisAudioHandler.currentReplayGainDecision`
   (mode, resolved mode, source track/album/untagged, signed `db`, `cutDb`,
   `boostDb`, the loudness `offsetDb` and `limited`: this song's boost passes its no-limiter room, so the limiter is needed) is reported as `replayGain` by `GET /v1/playback/status`; on
   desktop `native.mediaKitTransport[*].audioFilters` is mpv's own `af` read
   back and `replayGainDb` what the adapter meant the loaded file to play at.

   Queued songs carry their ReplayGain in `MediaItem.extras`, copied from the
   song row when the queue is built, and a deck source's tag keeps the value
   it was created with. After a sync run that wrote songs (a promoted
   snapshot or hydrated albums, whatever its final status), and on every
   external database change `LibrarySyncController` sees (the Android worker
   writes while the app is open; on resume it reconciles once, then polls
   about once a second for up to nine minutes while a worker may commit),
   it calls `refreshQueuedSongReplayGain()` without awaiting it. It is a queue
   edit (`_refreshQueuedSongReplayGain`, `prepareSources: false`, no network),
   and at most one waits at a time: a call made while one is queued shares it.
   It reads the queued ids from the library with one chunked `getSongsByIds`
   and patches the `replayGain*` extras where they differ, then publishes the
   queue once and refreshes the boost map (no volume); nothing changed,
   nothing published. It never applies a volume and skips the audible songs
   (the current one, and the incoming one during a cross-fade), because every
   later volume write re-reads a song's extras: the playing song's level never
   jumps. On iOS a refresh inside the last-3 s clip guard can still lower
   (never raise) the playing song's boost to the next song's refreshed value.
   The next song plays at the new gain (cut and boost;
   `_mediaItemOfSource` prefers the queue's copy over the source tag, and the
   refreshed boost map is what mpv reads at a natural join). The audible
   song's other queue copies keep the old gain too, so it plays at the old
   gain if it comes round again from the same queue (previous, repeat) until
   the queue is reloaded.

   Guidance. Playback settings explain what ReplayGain does (with a boost
   stage: it turns quiet songs up only as far as their peak allows; without
   one: it only turns songs down; either way raise the volume), each mode, and
   the Loudness presets (Quiet -18, Normal -14, Loud -11 LUFS and a Custom
   slider of -6..+8 dB in 0.5 dB steps; the Custom tile reads like "-11.0 LUFS
   · +7.0 dB from the ReplayGain reference"; separate copy per capability: Loud
   says "A limiter keeps peaks from clipping" only where
   `replayGainLimiterSupported` is true and "Raises songs as far as their
   peaks allow" otherwise, and a platform that cannot boost shows one line that
   it can only turn songs down). Playback is one flat page (ST1 P6): every
   choice (queue end, crossfade mode, ReplayGain mode, Loudness, Wi-Fi and
   cellular bitrate and format) is a `SettingsChoiceRow` that opens the shared
   choice sheet and calls the same form setter as before, and an Equalizer row
   (`EqualizerEntry`) leads the page. The Loudness choice autosaves with the rest of
   the page: only Custom's offset is part of the form signature, so switching
   a preset away and back writes nothing. The coverage line counts library
   songs with a usable track or album gain out of all live songs (not
   provisional, external or server-deleted), floors the percentage, names the
   untagged level (Automatic or fixed) or says ReplayGain is off, and points to
   rsgain and MusicBrainz Picard; `LibraryDao.trackGainMedian` returns it with
   the median in one SELECT and `replayGainLibraryGainsProvider` caches it per
   library epoch (`replayGainAutoUntaggedDbProvider` derives from it). The
   Now Playing info pager (and the desktop info grid) shows a ReplayGain page
   after Quality: `nowPlayingReplayGainProvider` re-reads
   `NavisPlaybackHandler.currentReplayGainDecision` (a `freeze: false` read, so
   the UI never changes playback) when the song, queue size, loading state or
   the ReplayGain settings change, never on a position tick, and is null for
   radio, no song or Off. It reads like "−6.2 dB · album (Smart)" or "−8.0 dB ·
   untagged (Automatic)" (real minus sign, one decimal, never "-0.0"); holding
   it, anywhere on the chip (the `InkWell`'s `onLongPress`, so a hold never
   also pages), opens Playback settings scrolled to the Volume (ReplayGain) section
   (`AppRoutes.playbackReplayGain`, read by `PlaybackSettingsScreen(
   focusReplayGain:)` after the form first builds). On the desktop grid the
   Quality and ReplayGain cells open track info and that section on click or
   hold. During a cross-fade the page may briefly show
   the outgoing song's gain.
   Schema 111 (`from110To111`) adds the nullable `replay_gain_untagged_db`
   column (null = Automatic) and leaves the stored mode and pre-amp as they are.
   Schema 112 (`from111To112`) adds `haptics_enabled` (default true) and
   `haptics_disabled` (default 0); see "Haptics vocabulary".

Linux, Windows, and macOS play remote audio via direct HTTPS (Range-seekable
through media_kit/libmpv) and fill the rolling cache with a sidecar download to
the same quality-keyed path. `LockCachingAudioSource` remains the mobile
single-pass path; its local byte-stream proxy is not reliably seekable under
libmpv. Ordinary direct HTTPS playback bypasses just_audio's request-header
proxy on desktop and passes the Navis user agent to media-kit. On Android the
player carries `AppConstants.userAgent`, so the vendored just_audio routes every
`http(s)` `UriAudioSource` through its loopback header proxy; `content://` (SAF
downloads), `file://` and `asset` sources are never proxied, because the proxy
can only fetch http(s) and a `content://` URI through it failed every SAF
download ("unexpected end of stream"). A completed
sidecar file is registered once and remains the authoritative cache byte and
track total. `rollingCacheActivityProvider` reports the in-progress write so
Storage & Cache does not look idle before registration. Desktop partial-byte
diagnostics read the active sidecar attempt's received byte count, including
its generation-specific partial write. A generation-scoped terminal callback
clears activity on success, cancellation, or failure; an older attempt finishing
cleanup cannot clear a newer attempt's activity. The response waits for the file
writer between chunks, so slow storage backpressures HTTP instead of queuing
audio in memory. Every desktop source is
a direct stream, so the resolver attaches the sidecar path even when a caller
asks for no lock caching (seek recovery, crossfade decks, songs whose
lock-cached start failed); otherwise a recovery reload cancelled the download
already running for the song.

**Next-song warm.** Once the current song is on disk (its sidecar or lock-cache
download completed, or it plays from a permanent or rolling file),
`_syncSidecarChain` starts the song that plays next: on desktop with the single
sidecar downloader, on Android with `prefetch()` on the next song's existing
`LockCachingAudioSource` (no response, so no replay buffer; ExoPlayer's later
request joins the running download, `_lockCacheWarm`; one source per cache
file: a rebuilt queue reuses the registered source (`_runningLockCacheSource`), a
first entry per file keeps it and a repeat of the song, in the batch or already in the
player, gets its own `LockCacheFollowerSource` (`_shareLockCacheSources`; a
`StreamAudioSource` with its own id whose `request` delegates to the writer, so it reads the
completed file first, joins the running download and never fetches the origin itself;
one source instance never sits at two playlist positions, and disposing an occurrence
never touches the writer; if the writer's cache file is evicted after completion, the next
request, from the writer or a repeat, downloads it again through the same writer, which
re-registers itself through `onDownloadStart`; a new occurrence takes its leader from the
registry or else the writer the player holds for that cache path, `_heldLockCacheWriters`,
so it never becomes a second writer; a request that arrives while a download is finishing
is answered from the completed file; the cross-fade deck follows the same rule:
a cache file has one writer across both decks and the registry, a writer stays on the
deck that built it (a cellular prewarm can replace that deck's list; a flagged writer then
lives on only as its followers' leader, and it is never moved to the other deck) and the
inactive deck never receives one, so `_inactiveDeckSource`,
used by `_loadInactiveDeck` and the mirrored inserts, gives the parked deck a
`LockCacheFollowerSource` of the writer the active deck holds for the same song, else a
plain clone. After a swap the playing deck therefore reads the other deck's writer through
followers: navigation warms, the next-song warm, the range priority and the keep window
still act on the one download, and decks alternate without a reload. The vendored
`retainDownloadForFollowers` flag, set when such a follower is built, keeps the
whole-file download and range fetches of a writer whose deck is disposed or reloaded
while its followers play (timeout recovery and handler disposal clear it on every writer
first, so their disposal cancels a download that restarted since; `_clearFollowerRetention`),
and the diagnostics `crossfade` section counts the `writer`, `follower`, `copy` (a plain
source of a lock-cached song, the pre-#653 bug state) and `other` (local files, direct
streams) rows of each deck; a row that falls back to a clone (queue and sequence lengths
differ, or the writer's song id is not the row's) stays a clone until a parked-deck
rebuild, because `_sequenceMatchesQueue` compares ids only; a queue replace in the swapped
state can leave one writer referenced by both decks, which is benign (the detach crash
there is pre-existing, #674)) and the
registry holds the source the player holds as soon as the native call returns, before any
cross-fade deck mirror (`_releaseTail`, `_applyMaterialisedInsert`, `_fillQueueBatch`; known limit: if the writer's native insert fails in the one-by-one fallback while its
repeat is inserted, the repeat downloads through an unobserved writer (needs a batch
failure plus a duplicate in the same batch); the warm pauses while the current song's Fast Seeking
range fetch is live; no source, such as a downloaded, fully cached or
deferred-tail song, is no warm). On both
platforms the next-song download is identified by its cache file, which names the quality,
never by song id: it is found through the queued entry that plays next
(`_nextQueuedItem`: `cachedFilePath` on Android, `sidecarCacheFilePath` on desktop, whose
stream URL is remembered per file, so a URL and a file never come from different entries;
no known URL is no warm), a running one into any other file is cancelled, also when its
song becomes current, the retry delay after a failure belongs to the file, a navigation
joins only the download of the target's own file, and the current song shows only its own
file's lock-cache progress. An entry not yet listed or still being reloaded keeps the
running download of its song. Its
completed file is available to normal cache-first resolution and seek recovery.
On desktop the end of a sidecar download adds its song to `_fileSwapPending`
(never the Android lock-cache progress, and not `_completedCacheFiles`, which
follows the current song and its cache file) and calls `_repairDepartedOffsetEntries`: as an
ordinary queue edit, `_repairOffsetEntry` replaces each non-current
direct-stream entry of such a song with the cached file, mirrored on the
crossfade deck, so Next plays the file instead of reopening the stream (#685).
A fresh source that is not a file (quality mismatch) drops the id; an empty
one (reload temporarily refused) keeps it for the next trigger (navigation,
crossfade end, recovery). A swap never touches the crossfade target: it is skipped while a fade
runs onto the entry (`_isCrossfading`, `_crossfadeTargetIndex`), and one whose
insert a fade overtook is rolled back like one whose song became current,
leaving the deck alone and the id pending. The set clears on a queue
replacement (`_replaceQueuePhase1`) and on a player recovery. The starved-with-file watchdog stays the safety net.
`_rollingCacheNextSongId`
defines "next" for this and for the Android stale-download and priority logic:
the logical (shuffled) play order, the current song under Repeat One (nothing
to warm), and the first song when Repeat All wraps. The warm runs at most once
per current-to-next pair (a warm that ended without a file is retried after
`sidecarChainRetryDelay` for that pair only), is never restarted by re-publishing
the finished current song while its file still exists: a non-empty sidecar
file counts as complete whatever the item's source kind (a reload from it keeps
the sidecar path), and `start` for a file already on disk returns before it
cancels another song's download. Refilling a deleted or empty current file
clears the pair and retry state before cancelling its warm, so the warm
restarts immediately after the refill. A warm is cancelled when a
skip, queue edit or shuffle makes it
neither current nor next or when the gate closes (setting turned off, link
cellular or metered, offline); when the warmed song becomes current
`start` sees the same song and path and continues the download. A next song
that is already a permanent or rolling file, a radio station, a missing stream
URI and the deferred queue tail do nothing. `PlaybackRuntimeSettings
.nextSongPrefetchAllowed` gates it: the **Prefetch the next song on mobile
data** setting (Playback, on by default, `app_settings.prefetch_next_on_mobile_data`,
schema 107) allows it on cellular or metered connections (`networkTypeProvider`,
native metered signal); turning it off asks for confirmation. The current song
is unaffected. `RollingCacheManager.enforceBudget(keepSongIds:)` never evicts
the current or next song, including when the budget is lowered in Cache &
Storage (`rollingCacheProtectedSongIds`). Startup maintenance reads the saved
queue in play order to protect its current and next song before restoration.

On Linux, Windows and macOS (only when media_kit drives playback, so not in
debug builds, which use AVFoundation), **Fast Seeking** (on by default) can bridge a remote
lossless original with an Opus 256 kbps stream opened at the requested
`timeOffset`. It requires server offset support and is disabled for radio,
external catalog songs, existing transcodes and lossy originals. A seek more
than two seconds beyond the known cached extent (or an unknown extent) bridges
immediately when the sidecar's active download rate is less than twice the
original bitrate; fast or unknown rates try a native seek first. The average
rate starts at the first received chunk, excludes paused time and is unavailable
until two seconds or 64 KiB.
The original sidecar keeps its song/path identity, full-stream URI and metadata:
bridge reloads never restart it, and only the complete original is registered
in the cache. If no sidecar is running, the bridge starts one for the original.
The existing playback-event listener pauses the sidecar's read loop while the
bridge loads or buffers with playback requested, applying stream backpressure,
and resumes on ready, Pause, lossless upgrade, song change or Stop. Seek
completion, cancellation and explicit Pause also recalculate that priority,
even while a queue edit suppresses player events. Cancellation and disposal
release the pause gate. Diagnostics expose `fastSeekBridge` (`format`,
`offsetMs`) and `sidecar` (`paused`, `bytesPerSecond`) without stream URLs.
If a remote recovery bridge reopen fails, recovery checks again for a completed
original before rebuilding the lossless stream at the song position without an
offset or bridge metadata. Remote bridge recovery gives that fallback sole
ownership of the original load, avoiding an additional restoration open. Its
request path and the `remote_retry.recoveryPath` diagnostic identify
`completedFile` or `original`, rather than the rejected bridge. Only a failed
original recovery proceeds to the existing silent song failover. An unbuilt
original rebuild also fails over when it still owns the failed queued song.
Play/Pause preserve that request's failover ownership, and Pause lands on the
next playable song paused. Newer seeks, selections and a removed occurrence
retire the request.

The song stall watchdog fires `remoteStall` (12 s) after a buffering remote
stream shows no position or buffered-position change. On desktop a direct
stream that has delivered nothing yet (raw position and buffered position both
0, `navisFirstByteAllowance`) gets `remoteLoad` (60 s) instead, once per song
and transport generation: the allowance is spent when that long timer fires, so
the reload gets the 12 s timeout, and a new song or navigation starts afresh.
A `timeOffset` stream (a seek) keeps the 12 s timeout. A refused or failing
server still errors at once; only a black-holed one waits (60 s, reload, 12 s,
skip). Radio and the other platforms are unchanged. A slow origin defeats the
watchdog: trickling bytes move the buffered position and `ready` blips cancel
it, so a song could buffer for minutes. A second, starvation watchdog covers
the case where the current direct stream's sidecar file is already complete
(and the stream is not a `timeOffset` transcode, radio, mid-crossfade, paused
or at its end): once the player has been buffering for `starvedWithFile` (2 s),
neither progress nor brief `ready` blips restart that wait. A `ready` at the deadline
only marks the song overdue: its next buffering event recovers at once. A song
or source change, Pause, stop or recovery clears the wait. It then calls
the ordinary remote recovery (`stream starved, file complete`, trace decision
`starvedWithFile`), whose single retry per transport generation reloads the
song from the completed file at the current position through
`_trySeekViaCompletedCacheFile`. Streams without a complete file keep only the
no-progress watchdog.

libmpv therefore opens the credential-bearing `stream.view` URL (and radio
stream URLs) itself. Its built-in ytdl hook would retry any http(s) URL that
fails to open, such as a 404 stream, through a yt-dlp or youtube-dl found on
`PATH`: the full URL becomes a subprocess argument visible to other local users
and is requested again. media_kit 1.2.6 exposes no option for this, so the
vendored adapter sets `ytdl=no` on every player beside `force-seekable`; a
libmpv built without Lua has no hook and ignores the property.
mpv releases up to 0.41 also open https streams without checking the server
certificate (`tls-verify` defaults to off), so a man in the middle could read
the token. `main.dart` calls `configureDesktopStreamTls`, which sets
`JustAudioMediaKit.tlsVerify` on Linux, Windows and macOS, and the adapter then
sets `tls-verify=yes` on every player. All three bundles are Navis's own
libmpv builds (`tool/libmpv/`) whose FFmpeg TLS reads the system certificate
store (GnuTLS on Linux, Schannel on Windows, SecureTransport on macOS), so no
CA file is passed; Navis's own API client already refuses certificates the
system does not trust. macOS's trust evaluation also covers certificates the
user trusted in the keychain (a private CA); that case is not covered by a
runtime check. SecureTransport supports TLS up to 1.2, so a TLS 1.3-only server
cannot stream on macOS although sign-in (Dart's own TLS stack) works. For IP-literal hosts the host name is not matched but the
certificate chain is still verified. `tool/stream_open_diagnostics.py` guards
the self-signed refusal at runtime on Linux and macOS (its HTTPS fixture is
`https://127.0.0.1`).

The vendored desktop adapter observes libmpv's `metadata`
property through media_kit 1.2.6's `NativePlayer.observeProperty`. It reads
`metadata/by-key/icy-title`, `icy-name` and `icy-url` with `getProperty`, mapping
these to just_audio's ICY info and headers. Only `icy-title` supplies a song
title; `media-title` is ignored because mpv substitutes a URL or filename
before stream metadata arrives. Until then Navis displays the station name.
Genre metadata is ignored. A changed title emits a playback metadata event; source loads and playlist entry changes clear the old metadata.
Reads check the native `path` and a revision token so a previous source cannot
publish a late title. Observers are removed before native player disposal.
Android/iOS keep the native just_audio ICY path.

Remote stream recovery is generation- and song-scoped. A failed remote source
receives one retry at its current (or user-requested seek) song-time position.
Recovery uses the seek lane and its cancellation token, distinguishes its
automatic request from a user seek so Play can rearm a failed source while
queue edits hold the reload, and prefers a completed
local cache file, then reuses `_shouldSeekViaTranscodeOffset` and
`_seekViaTranscodeOffset` for a linear transcode on a capable server. This also
reopens an offset stream at the current song time, rather than its previous
`timeOffset`. Otherwise a lock-cached source rebuilds as a direct stream and a
direct stream reloads at that position. Recovery retains Play/Pause intent and
runs silently. An error at the known song end advances without reloading.
A second failure marks the song failed and advances to the next playable
queue item when available, retaining the latest Play/Pause
intent. A failed retry yields to a newer transport command or selection before
advancing.

On Android, the vendored progressive source uses a
`DefaultLoadErrorHandlingPolicy` override: an HTTP response with no sized
request, valid `Content-Length`, or sized `Content-Range` returns
`C.TIME_UNSET` from `getRetryDelayMsFor`. Media3 (checked on 1.4.1, not re-checked on 1.11.2) otherwise treats a
progressive stream with unknown length and duration as live, retries from byte
zero and replays the song (or the previous `timeOffset`). A fatal error reaches
the existing handler recovery instead. Response headers come from
`LoadErrorInfo.loadEventInfo.responseHeaders`; empty headers (connection
failures), sized/ranged loads, and non-HTTP sources keep the default policy.
Radio initial loads and reconnects explicitly set
`ProgressiveAudioSourceOptions.androidUseDefaultLoadErrorHandling`, preserving
Media3's live-stream retry behavior.

Android Repeat One on a progressive HTTP item (including the mobile loopback
cache proxy and direct `timeOffset` streams), and Repeat All on any playlist
containing such an item, keep the requested Dart loop mode but use native
`REPEAT_MODE_OFF`. Repeat All ownership covers cached-file items too: enabling
native ALL on a file can preload a second occurrence of a future stream before
that stream starts. Eligibility is checked across the current timeline, not
previously decoded sources that have left the playlist. Media3's 180-second
lookahead must not wrap the queue and prepare another occurrence of a source while its
unknown-length, unseekable period is playing. A future occurrence can read the
completed cache with a known length and publish a different, exact duration on
the shared source. Media3 then repairs the incompatible queued period by seeking
the playing period to its current position; its unseekable map clamps that seek
to zero without a discontinuity. Repeat All can therefore restart a song before
its end in a single-song queue or a queue short enough for lookahead to wrap.

`setPauseAtEndOfMediaItems` is enabled for every eligible Repeat One item and
only the last item of an owned Repeat All playlist. Other Repeat All items
auto-advance normally. The end-of-item PlayWhenReady reason schedules a seek to native zero:
the current index for Repeat One, or index zero at the last item for Repeat All.
`STATE_ENDED` is an idempotent fallback and does not publish `completed` during
an owned repeat. A command revision consumes each boundary once and invalidates
pending work on Pause (even if native playback already paused at the boundary),
Stop/disposal, seek/selection, playlist replacement or item transition.
Loop-mode changes retain an already owned pause and apply the latest requested
mode when consuming it. Each scheduled action captures the current timeline
window UID; the retained pause-policy UID only signals a former owned pause.
Appends, inserts and moves preserve the captured UID while its occurrence
remains current.
Repeat One restarts at its current index; Repeat All checks again that it is
still last before wrapping. If an append or move makes the paused boundary
non-last before the posted callback runs, the same guarded decision resumes
native playback without seeking so Media3 advances into the next item. The
end-pause may also arrive after the append timeline: scheduling accepts that
now non-last boundary rather than rejecting it on the new last-item policy.
If native playback has already reached `STATE_ENDED`, the guarded action seeks
to the newly appended next item before resuming; setting PlayWhenReady alone
cannot leave ENDED. Timeline changes and the ENDED callback share this recovery.
The UID of the occurrence whose end-pause was enabled is retained while native
playback is paused. An app-thread mode change or root-playlist removal can
instead arrive while `getPlayWhenReady()` still reports true, clearing that
policy snapshot before the native pause is delivered. The end-of-item reason
therefore arms a valid current boundary independently of eligibility; ENDED with
Play requested but native PlayWhenReady false also schedules recovery. An empty
timeline has no current UID and still publishes completion. Both orders release
the obsolete pause after a mode change or removal of the last eligible stream
elsewhere in the playlist, while the paused occurrence remains current. A post
captured for an old UID cannot restart its replacement. If the current occurrence
is removed while the engine remains ENDED, recovery captures the new current UID
instead of adopting the removed occurrence's stale pause-policy UID. This lets a
remaining streamed item restart, or Repeat All wrap a remaining file-only queue.
Before consumption, native repeat and pause-at-end policy are recomputed from
the current playlist. Switching Off resumes a non-last boundary (or advances to
its successor if already ENDED). At the last item, Off resumes without seeking
when the engine is not ENDED, including after a scrub followed by a late end
reason; it publishes completion only when the engine is truly ENDED, without
scheduling another boundary. A stale ENDED listener callback while Play
is requested and the engine is no longer ENDED does not publish `completed`,
including on file-only queues. Late end reasons after resume cannot re-arm it.

A seek after a boundary has been captured consumes the old restart and resumes
at the requested position for both modes, only while Play remains requested.
An ordinary in-item seek re-evaluates loop policy after seeking, so it re-arms
the pause-policy UID even without a media-item transition or PlayWhenReady
change. Removing or replacing a captured boundary occurrence cancels both the
post and the paused boundary retained for explicit Play. A Repeat One removal
that leaves any successor already READY, streamed or local, can still need
explicit Play; no fresh ENDED recovery is available in that case. This also
occurs on the original implementation. An explicit Play that reuses a pending
post can itself be lost if the current occurrence is removed before that post
runs: two commands in one main-looper turn leave the READY engine paused.
Under owned Repeat All, removing the playing last song can start item 1 rather
than item 0: Media3 selects item 0 and reports ENDED, which the bridge interprets
as item 0 ending. This also predates the boundary fixes.

Paused queue edits refresh the pause-policy snapshot. The legacy paused-ENDED
rewind still applies when no boundary UID is retained; with a retained boundary,
mode and queue changes can instead leave the engine ENDED, publish completion
under Off, and make the next Play advance to an appended song rather than replay.
Item/timeline changes and source replacement re-evaluate
eligibility and the last-item pause policy, so an append while playing enables auto-advance and removal can make
the current item last.

Two pre-delivery races remain: Pause then Play before any native boundary signal
can resume into the next song under Repeat One, and a seek made before a delayed
end reason can be overwritten by a restart at zero under Repeat One/All. The Off
form previously left the last item paused; it now resumes its current position
when native state is not ENDED, rather than restarting or staying paused. The
app-visible state does not distinguish the former from an ordinary in-item Pause/Play, or the latter
from a fresh EOF after seeking. These cases need native signal identity/timing
rather than treating every armed pause policy as an already reached boundary.

The native tail event followed by zero preserves just_audio's existing
same-index `autoAdvance` event. Its pairwise detector checks a backwards jump
for both plain and offset unknown-duration items. The existing handler then
reloads an offset source from song zero exactly once; no second Dart repeat
controller is added. Playlists containing only local/asset items, radio's
default-retry opt-out, HLS/DASH, and Repeat Off retain native behavior. Repeat
One on an ineligible current item also retains native behavior.
Shuffled and deferred queues retain their existing Dart-owned wrap policy.
Progressive HTTP Repeat One loses gapless restart, and Repeat All loses the
gapless join at the queue wrap; ordinary in-queue auto-advance is unchanged.
Normal repeat-one crossfade continues to prepare and promote the same queue
occurrence on its second deck using `_desiredLoopMode`; each deck retains Dart
`LoopMode.one`. Repeat All crossfade still resolves the first item from Dart's
requested `LoopMode.all`. A successful handoff pauses the outgoing deck,
cancelling its pending native restart. If native EOF wins before a repeat-one
fade starts, the existing position-wrap checks retry the fade on the next cycle.
Smart repeat-one continues to skip crossfading. Desktop and iOS are unchanged.

Seek recovery also detects a remote
seek that landed correctly but remains buffering. Background phase-2 queue
fill failures never reload or clear the active start item. Loading an uncached
remote (external) song has `NavisPlaybackTimeouts.remoteLoad` (60 s) rather
than the 12 s load deadline: the server fetches the whole file before it sends
the first byte, which on a first play routinely took longer, and the abandoned
load left the song idle even after its sidecar download finished. Before the
player opens such a song, the handler warms the stream and waits (cancelled by
any newer command) until the server answers. On desktop and for a direct-stream
source that is a two-byte request whose body is cancelled even when the server
ignores Range, rather than downloading the whole song before playback. On
Android a song whose lock-cache source the player will hold (the start song of
a queue load, the target of a navigation) is warmed by that source's own
`prefetch()`: the one whole-file origin fetch (it joins a fetch in flight,
resolves at the response headers, is a no-op for a finished file), so the origin
is asked once, not once to warm and again for the load. The source is chosen by
identity, never by song id, so a recovery or offset reload that builds a direct
stream keeps the two-byte warm and starts no fetch on an unused source. A
superseded wait leaves that fetch running. This is needed because
the players give up on a silent connection long before the server has the file
(ExoPlayer after 8 s, also through the lock-cache proxy) and the server answers
at once afterwards. Manual Next, Previous and queue taps use the same
warm-up for an external target backed by a remote source (including remembered
remote rows), with the remote-load deadline for both native seek and reload.
Local files retain the four-second control deadline. A timed-out navigation
rebuilds at the requested occurrence first; only a failed rebuild advances.
The requested `loadingSongId` remains visible through that recovery.

On Android a lock-cache download otherwise ran to completion after the player
had moved on; on a slow link a skipped song's download starved the new song,
whose first load then timed out. When the current song changes, downloads of
songs other than the current, the navigation target and the next three are
cancelled
(`LockCachingAudioSource.cancelDownload`, a Navis addition to the vendored
just_audio) and their partial files discarded; a request for the same song
arriving meanwhile waits for the cancelled fetch to unwind and starts a fresh
download instead of failing with it. The navigation target and the next three
songs in play order (wrapping under Repeat All; none under a user Repeat One)
keep their downloads (`_lockCacheAheadSongIds`), because the player prepares as
far ahead as its buffer budget (180 s, 32 MB) reaches, so short songs put a
fetch it started three items ahead, and dropping it would ask the origin again.
While a range fetch plays, all of those downloads pause, not only the current
and next. Disposal closes every lock-cache writer it can reach (registered,
held by a deck or finished and evicted) with `LockCachingAudioSource.close()`: a
terminal cancel that also stops a fetch still starting, makes later requests fail
and waits for a download already finishing to publish its file, within the 2 s
disposal bound (#720). Recovery
joins a cold writer rather than duplicating it (#670): when the 12 s stall
watchdog, a player error or a user command recovers a lock-cached song whose
writer is downloading with nothing received yet, at position zero,
`_joinColdWriter` waits on that writer through `_warmRemoteStream` (trigger
`recovery`, trace `joinColdWriter`, bounded by `remoteLoad`) instead of
rebuilding the song as a direct stream, which would be a second origin request.
Once the origin answered, a song still failing is rebuilt with
`preferLockCaching`, reusing the running writer; that rebuild does not spend
the song's retry, and one join per song and transport intent means a second
stall gets the direct-stream retry. A join that ends in `error`, `timeout` or
`superseded` hands over to the recovery that follows (a second network check
first, skipped when the request is gone), where the pending-request branch
decides and may not rebuild at all. The stall watchdog stays
cancelled while a recovery is in progress and is re-synced when it ends. Known
remaining duplicate origin requests for a slow remote song: a writer that was
never flagged (its row fell back to a clone) has its range fetches cancelled once when
the other deck removes or rebuilds it (a flagged writer is kept by
`_cancelRemovedStreamRequests`, which honours the retain flag), a stall on a
song that already received bytes still rebuilds as a direct stream, and a range
fetch beyond the cache carries the 60 s header deadline too. A writer remembers
an origin HTTP error on the whole-file fetch (never a
cancel, timeout or socket error) for `failureCooldown` (30 s, monotonic clock):
a 4xx at once, a 5xx only as the second HTTP-error answer in a row, so one
transient 5xx heals silently and a dead origin costs two hits. `request` and
`prefetch` then fail with it without contacting the origin, after the
completed-file check, so the player's 500 retries of a dead song and a seek
after a warm that ended in `error` stay on the loopback (#670). `clearCache`,
`close` and a successful fetch clear it and the count; `cancelDownload()` does
not.
Desktop already keeps a single sidecar download.

While an Android lock-cached song has a live origin range, playback is requested
and the native forward buffer is under 30 seconds, the whole-file downloads of
the current song and the kept songs ahead pause. The ahead lookup requires the
logical queue index to still name the current song, including during queue
transitions.
Range activity, native buffer events and the existing position ticks recalculate
this priority without another timer. Pause, song
change, queue replacement, Stop, disposal and player retirement release it;
range completion/failure or a full forward buffer resumes the downloads too.
Pausing preserves the `.part` prefix and suspends the main body's inactivity
deadline, which restarts on resume. If the paused main connection later fails,
the existing cleanup discards its prefix; independent playing ranges survive.
Ranged main-download resume remains unsupported.

Every Android deck uses a 180-second min/max forward buffer with a 32 MiB
allocator target and byte thresholds taking priority over time. Playback start
and rebuffer thresholds remain 2.5 and 5 seconds. This reserve helps ride out
brief outages; it is per player and does not cap whole-file cache downloads.

The mobile lock-cache proxy rejects a ranged response with an unknown content
length with HTTP 500 and closes it. It cannot construct a valid `Content-Range`
without the end byte; returning an error lets ordinary remote-source recovery
retry with direct streaming instead of leaving the native request unanswered.
Sized ranges and reads from the completed cache file keep their normal responses.
Unknown-length non-range responses use HTTP chunked framing, including the
terminal zero-length chunk, so a keep-alive connection cannot hide end-of-stream.
Empty HTTP 500 responses explicitly send `Content-Length: 0`. The stream proxy
owns each local socket from acceptance, so a client disconnect cancels its
origin range even before origin headers arrive or while the body is silent.
It writes sized/chunked HTTP responses with `Connection: close`, preserves
header validation and aborts failed bodies without a terminal chunk. Proxy
shutdown closes its detached sockets. A cancelled range never subscribes to
its origin body later if its returned stream gains a listener.

Album-style queue replacement is lazy: the active transport queue prepares the
tapped song first, then fills the remaining sources in phase 2. Phase 1 pauses
and stops the active player and cancels/pauses the crossfade deck before remote
warm-up. It publishes the selected song's metadata immediately when its row is
known, with `isLoading` and `loadingSongId`, before resolving or warming its source.
`_mediaItemForSong` builds both pending and source-resolved items with the same
title, artist, album, duration and resolver-owned art URI; final publication
adds source extras and cached artwork. `_supersedeQueueWork`, the existing
queue-replacement metadata anchor and `_emitSnapshot` keep snapshots and
`_setCurrentMediaItem`/`mediaItem` on that pending target while old native index
events arrive. Queue replacement (IDs or supplied rows), navigation (including
deferred jumps), recovery and eager setup use this authority. The UI's existing
`PlaybackStartupObserver.beginPlaybackSelection` also accepts its provisional
song row before `QueueController` persists/readbacks API results, so search,
Trending and recommendation taps publish without waiting for that work.
A navigation onto a cold remote song that is already in the player (the
materialised branch) warms its origin first (`_warmRemoteStream`, up to
`remoteLoad`) and leaves the old deck playing meanwhile. `_warmMuteArmed` then
holds that deck silent and pinned until the load applies its source
(`_warmMuted` = armed, loading and source not in the player): every
playing-deck volume write goes through `_writeActiveVolume`, `_syncNativeLoopMode`
pins native repeat-one so the old song can neither advance onto the silent
origin nor finish the queue, and the snapshot reports `loading` so Now Playing
shows the remote-loading spinner. `_completeQueueLoad`, and a supersession that
is not itself a load, release the mute; a superseding load inherits it. The warm
records `remoteWarm` trace entries and the lane start `navigateLaneStart`.
On desktop the same branch waits on the target's sidecar download instead of an
origin warm (#692; `_waitForSidecar`, same mute and pin when `_sidecarWaitFor`
finds the song, its stream URI and a `sidecarCacheFilePath`): it starts or joins
the download, and when the file finishes swaps it in with `_repairOffsetEntry`
holding the navigate lane, so the player opens `file:`. A first chunk without a
finished file opens the stream URL only `desktopRefetchGuard` (3 s) after that
chunk, because a request within ~2 s of the origin's first answer makes Octo-Fiesta
fetch the song again; a download ending with no file or no first chunk within
`remoteLoad` opens it at once. `_syncSidecarRollingCache` and `_syncSidecarChain`
never displace a download whose song is `_loadingSongId`. Natural gapless advance
onto a song whose download is in flight is not covered.
`_writeActiveVolume` takes no level. While a load has not landed (loading or a
pending queue, and the loading song's source not in the player) the queue already
names the next song, so it writes `_heldGain` (the ReplayGain factor last written
for a landed song) times the user volume, ducked or not; only a write for a landed
song raises it. Before each such write the factor is lowered to the song of the
entry the player is on, as the old queue can still move by itself, and such a
native index event writes once (not during a cross-fade). A radio item's factor
is 1. A cross-fade writes the playing deck by the song on it, never by a waiting
pick. Where a source can start to sound earlier (a queue apply, a
navigation seek, a queue reload, the cross-fade swap) `_lowerHeldGain` folds that
song's factor in, so later writes are lowered before that load, at the price of
the old song being quieter for a moment. It changes the factor, not the player:
a native song change (Next, a tapped queue row, Play during a held apply) can
still sound above its level for a short moment. A queue reload after a timeout
and an apply on an empty player also write the incoming song's level before the
load (`_reloadingItem`). A superseded apply or seek writes the held level once
before it ends (`_levelSupersededSource`).
A queue move, removal or into-window insert that shifts the playing row sets
`_reorderMetadataAnchor` (via `_anchorPlayingRow`) before the native edit, because
the native index event follows the edit late; `_resolveCurrentQueueMetadata` passes
it to the same `navisResolveQueueMetadata` until the player reports the new index,
any other index or a replacement; a following edit re-anchors the same song by item
identity, and a failed native edit drops it. It is separate from the replacement
anchor, which also means "a replacement is loading". A playing song moved behind the
loaded window is not anchored.
When provisional persistence starts over radio, the existing station and metadata
subscription stay alive until the queue loader accepts the replacement. Failed
persistence republishes that station's current metadata; radio callbacks cannot
replace the pending song media item while persistence is in progress.
Generation/token checks reject superseded preparations before publishing or
applying sources. When failure is handled, metadata returns to the source the
player actually holds, or clears for an empty player. Pending display does not
start a scrobble session for a song the player has not reached; audio_service
reports loading while the selected source is unready and retains native queue
coordinates. Android notifications/lock screen/AVRCP and the existing MPRIS and
SMTC media-item subscriptions receive the same publication as Now Playing,
mini players and the desktop bar. A hung stop retires the deck and continues
loading the selected song on the rebuilt player. A failed phase-1 load clears
the current item of an empty rebuilt player before recovery; the queue lists
stay whole. Abandoned players receive independent fire-and-forget mute and pause
requests before stop/dispose, so a hung cleanup cannot leave them playing.
Stall watching, remote failure recovery and ReplayGain lookup wait while a
selection is loading or a logical queue replacement is pending. Snapshot and
media-session metadata are published from the same resolved queue item.
ID and supplied-row inputs share one replacement lifecycle for admission, lane execution, early logical
persistence, fill, completion and timeout advance. The ID adapter canonicalizes
identities before Match Flow expansion and reads rows inside the lane. The row
adapter rereads local retired identities and local Match Flow expansions; mixed
queues containing external rows retain every supplied row and bypass expansion.
Replacement row resolution checks cancellation before either loading or clearing
the queue; empty-result clears retain generation ownership across native awaits.
Timeout recovery retains the adapter's IDs or rows in play order without reshuffling.
Advancement follows the next resolved occurrence mapped back to its input position,
preserving duplicate occurrences when rows are missing during resolution.
Eager queue loading and saved-queue restoration keep their separate contracts.
If library rows are missing during ID resolution, Match Flow expansion, or a canonical
reread, the selected occurrence is remapped past those missing rows; duplicate
song occurrences keep their relative position. Until phase 1
lists a replacement, `PlaybackSnapshot.queueSongIds` is the requested (pending)
order. From then on, and before the player is given any source, the queue lists
themselves hold that whole order: the start song (and an iOS preloaded next
song) materialised, every other song deferred. Phase 2 moves each batch from the
deferred head or tail into the materialised queue in the same step as its native
call succeeds, songs before the start nearest first. Whatever stops a fill (a
failed or newer command, Stop, a timeout) therefore leaves an ordinary partly
released queue, and nothing has to be put back. Nothing cancellable runs between
the listing and the first load (the loop mode is written once the load succeeded,
and again when a cancelled load ends; only an empty player takes a volume write
first). A batch that fails after a newer command drops none of its songs. After a
failed first load the lists keep what the player still holds, so a kept iOS next
song is not released twice. Exactly one queue is listed at any time: its songs,
shuffle, unshuffled order, repeat, row and position. A replacement is held aside
(its modes are only shown) until `_listQueue` lists it, so until then the old
queue stays as it was, playing on. A replacement that fails before that, or is
given up (Stop, app close), leaves the old queue with nothing to put back. The
listing is final: from then on only the new queue exists and it is what gets
saved. If its start song then fails to load natively, the whole new queue stays
listed and saved on that row at 0:00 with its own modes, not playing; the player
stays silent, and Play or a tap loads it. That is for a queue that had none
before it, and for a new queue of several songs. A new queue of one song over a
listed one gives that one back when its start fails (refused or timed out): the
old songs, modes, row and position are back at once, listed, saved and not
playing (a Play pressed while the new song loaded ends with it), in the state of
a queue restored at start-up, also at 0:00: Play or a seek loads them
(`_restoreReplacedQueue`); a Repeat pressed meanwhile stays, and songs a sync
renamed meanwhile come back under their new ids. The player is emptied of the
failed song by a job in the queue lane (`_emptyUnheldPlayer`), which looks when
it runs: a queue that work before it loaded stays, and a newer command that
drops the job is followed by a new one. While the player does not hold the
listed queue, an error it reports is not that queue's and is ignored, except a
local file that did not open while its load runs, which is that load's (a late
Android float output or effect failure rebuilds the player and loads the listed
queue at its own row and place). The
row and position are those of the moment the new song took over the player. The
old queue also comes back when a further tap fails before it is listed. A failure the player reports
only after the load returned (desktop, or a cast renderer) does not restore: a
one-song tap that fails there still replaces the queue. With several failed one-song starts
in a row the queue from before the first comes back. It does not once the user
has moved on: an edit that waits on the start stays with the new song (one made
while the song is still prepared waits behind the preparation and goes to
whatever is listed then; if a further tap made meanwhile then fails too, the old
queue does not come back), and after a Stop, a Clear (also an empty replacement)
or a station the old queue stays gone. A like given meanwhile is on the queue
that comes back. The queue's own upkeep (a renamed song, new
ReplayGain, repaired sources) is not an edit. While the player does not hold a
listed queue (a start that failed, or a restore), a queue edit changes the lists only,
with no native call or load: the start row follows its song (removing it takes
the next row, or the previous one at the end), the result is saved, the media
session publishes that row, and Play loads it. A queue edit that finds a player
which does not hold the listed rows treats it the same way, and an insert into
the player (a move,
Play next or add that brings songs into it) first checks that it still holds the
listed rows: one that does not takes nothing, so none of those songs leaves the
queue as unplayable. Only the rows are checked, not whether the player takes an
insert: songs a player with the right rows refuses still leave the queue, and a
queue fill makes no such check.
Removing the only song is Clear:
the lists and the saved queue are emptied at once, before the player stops. A
seek is ignored on a new queue whose start failed and on a restored one whose
last load failed: it never plays, skips or changes the row or the saved place. A load timeout keeps the listed queue too, and its recovery may
advance to the next song.
While a replacement is still coming, Next, Previous and a row tap select within
it (while a one-song replacement resolves they act on the old queue and give the
new one up), a shuffle press belongs to it and is dropped if it fails before
listing, and a repeat press applies to both queues (also while a tapped song is
being saved). Such a shuffle press waits while the new queue's rows are still
being read. Android Auto's Resume Queue is a newer command too: it drops a
replacement that is not listed yet and resumes the listed queue, and once a
replacement is listed it is the one resumed; only with nothing listed (or a
station on) is the saved queue read. A command from the car (a media id or a
spoken search, prepare too) may look its songs up for a while. Arriving cancels
nothing: only reaching a load does, so one that finds nothing shows its own
message and an older one still loads. Among car commands the newest that reached
a load wins. Pause, Stop, Clear, or a selection made in the app makes a pending
one give up; a plain Play, Next or Previous does not. (An Instant Mix fetches
inside the mix, outside this rule: one started in the app, or Same Vibes or
Personal Radio while it still fetches, does not stop a pending car command, and
one started from the car makes older ones give up even if it then loads
nothing.) Preparing
Resume Queue replaces nothing and overtakes nothing. Clear empties both; a
station start gives the incoming one up and writes a pending or failed save of
the listed one first. A replacement whose songs are all unknown, or whose song rows cannot be
read, is given up and the old queue stays; an empty one still clears. A start-up
or prepare restore that a newer queue command overtakes lists nothing. A restored
queue keeps its saved place while its source loads: until the load is applied,
every save writes that place, and a load ended early (Stop, failure) leaves the
queue unloaded at it, so Play resumes there; only a skip to another row starts
that row at 0:00. The saved repeat mode applies before the load, so a press
during it stays. A restore
whose load fails or times out lists the queue unloaded again and keeps it
on disk, so the next Play tries again and no other queue takes its place (only a
queue with no playable source falls back to another, never one whose load a
newer command such as Keep Current ended). Songs that left the
library, and songs the server no longer has that no download can play
(`_goneSongIds`), leave the queue when it loads. Every restore runs in the queue lane, so an edit made while
it loads applies to the whole queue, and a Pause or Stop made while Resume Queue
loads wins. A save always
describes the listed queue, never an incoming one. It writes the songs, not just
the place, while a song save is pending, after a failed one, or when the listed
ids differ from the last ones written; a song the library no longer has is left
out, so it cannot fail the save of the others; anything that clears the saved queue
forgets those ids. Nothing schedules a save once closing began, and only the
closing save then brings the saved songs up to date. Play also loads any listed
queue over an empty player once the queue lane is idle, waiting for a stopped
load that is still unwinding; a queue whose start song never loaded is loaded
even while the lane is busy again (the load queues behind the edits). A restored queue that
has not been played stays at its saved row and position until a newer queue
lists its songs over it, and Next and Previous go from its row. Editing it
changes only the list and the saved queue; nothing loads for an edit. Play,
prepare and Android Auto's Resume Queue then load the listed queue, never the
saved one: the save of an edit may still be waiting, running or have failed. An
output switch loads it too, at its saved place, and the player holds it from
then on. While a queue's start song has not landed, a failed far jump puts
it back on that queue's own row and saved place, and a tap or Next rebuilds the
player around the target even if a stopped load left the songs in it. A far
jump that fails under a newer queue which then fails too leaves the old queue
listed on its row, and Play loads it anew from the start of that song, passing
over offline songs, which stay queued. A seek
whose restored load fails leaves playback paused unless a newer Play or Pause
came after it. A load that ends saves the row the player is on, and songs a
stopped fill already added are published. Keep Current, a shuffle change and the
next shuffle pass publish the final queue and schedule its save before the player
is cut (`_cutPlayerTo`), so a save, newer command, failure or close during a
native call finds every song, and released songs leave the deferred head only in
the step that lists them in the player. A removal that landed still counts after
a newer command: once a cut has begun, a tap on a removed row does nothing. A
player that then does not hold the listed rows is loaded with them again. Keep
Current that cancels a load which had not landed its start song loads the kept
song when playback was asked for, a restored queue at its saved place. Where the
load of a restored queue that it cancels reached the player anyway, that load is
cut in the player instead; without a Play, one that did not stays unloaded at
its saved place. A tap or Next made while that load unwinds waits for Keep
Current and never drops it.
`hasPendingLogicalQueue` is true while the order is pending or a multi-song
replacement loads; queue UIs should display the IDs but avoid remove, reorder,
or play-index actions until the transport queue catches up.
Player transport controls distinguish that background queue fill from an
unready selected remote source. They also show remote buffering after the
queue operation ends and show the pending target's metadata immediately. A ready
selected source keeps its play/pause icon even if the rest of the queue is still
filling.

#### Released queue window

Long queues are not handed to the native player whole. `NavisAudioHandler`
keeps `_queueItems` and the native playlist one to one and keeps the rest of
the queue in two Dart-only lists (`NavisQueueWindow`,
`navis_queue_window.dart`): a deferred tail of songs still to come and a
deferred head of played songs released from the player. The logical queue is
head + materialised + tail, so a logical index is the native index plus the
head's length; snapshots, persistence and every index-based API (jumps,
remove, reorder, insert runs, merges) use logical indices, while
`playbackState.queueIndex` stays native, paired with the materialised `queue`
that MPRIS, SMTC and Android media sessions see. Skip capabilities compare
the logical index with the logical length, so Next is unavailable at the end
even when played history has been released. System queue skips,
removals and inserts convert materialised positions to logical positions at the
handler boundary, after the projection wrapper adds its queue-window offset.
System remove-at and insert commands use the logical queue edit API; inserting
into an empty queue loads the supplied song through the ordinary add path.
Replacing, restoring, or rebuilding a queue longer than 256 songs materialises
32 songs before and 32 after the start song; earlier songs go to the head and
later ones to the tail. When fewer than 12 materialised songs remain after the current one, one
page of 32 is released with a single `addAudioSources` append; once more than
48 played songs (`behind` 32 + `trimSlack` 16) pile up in a long queue, the
oldest beyond 32 move to the head with one range removal. Releases and trims
run as idle queue lane work and never cancel a user command.
Clear queue empties all three lists at once, publishes the empty queue to the UI
and media session and empties the saved queue without waiting for the player, so
closing, a task removal or a hung native call cannot bring the cleared queue
back; no restore reads the saved queue while that clear is still owed. A native
edit that returns after it writes nothing. If a native call of the clear hangs,
or a newer load overtakes it and lists no songs, that load's completion finishes
clearing the player and the saved queue. A timeout reload that Clear overtakes
writes no list, current song or save. An Add, Play Next or Keep Current that
starts an empty queue plays, unless a Pause or Stop arrives after it: then the
song is listed and silent. Known gap: a Stop while that song still resolves
gives the load up, so it is silent but not listed.
While a tapped song is still being saved, the queue stays the one before the
tap: edits apply to it and seeks are ignored. Retaining the current song while
its own one-song queue is still resolving or loading waits behind that load
instead of superseding it, so the song is not loaded twice; if the load fails and
the old queue returns, the retain fails. While the queue is still resolving, this
wait applies only when the replacement supplied song rows, not ids alone.
`PlaybackSnapshot.queueSongIds` always lists the whole logical queue, so the
Queue UI shows and edits every song. Tapping a deferred song within 64 of the
window (either side) releases through it, and a page more for Previous, then
seeks; farther taps rebuild the player around it, materialising only that
window, and keep the old queue playing if the target cannot load. Removes,
reorders and inserts entirely inside the head or tail are Dart-only; a
reorder reaching into the head releases it first. Songs that cannot be
resolved when released are dropped, except that a song that is only
unplayable for now (offline without a cached copy, or no server session)
stays deferred with the songs farther from the window: following songs in
the tail or earlier songs in the head. Tail releases back off and retry; a
backward jump can release the playable head suffix and leaves unavailable
history queued for a later attempt. Shuffled queues defer like any other (see Shuffle below).
Repeat-all stays off natively while the initial logical queue is filling,
anything is deferred on either side, or shuffle is on for a multi-song queue.
The player never wraps early; the reported repeat mode is the user's, and at
the end of the last song Navis starts the next pass itself. If the selected
song completes before the initial fill finishes, the shared completion path
continues at the next logical occurrence once filling settles. Only Repeat One
may loop the temporary one-song playlist.
`GET /v1/playback/status` reports `materializedLength`, `deferredLength`,
`deferredHeadLength` and release counters. The queue window model test
(`queue window model` in
`test/src/features/player/data/navis_audio_handler_navigation_queue_test.dart`)
runs 500 seeded random sequences of navigation, auto-advance, edits and
shuffle and pre-shuffled replacements (including cold external HTTP selections)
against a tiny window. It checks all active, inactive and retired players against
snapshot/media-session metadata on every structural emission, then the queue,
index, native playlist and saved queue after each settled step;
`NAVIS_QUEUE_MODEL_SEEDS` changes the count.

Shuffle is owned by Navis, not the player (`_shuffleEnabled`,
`navis_shuffle_order.dart`). Native shuffle is never enabled: it can order
only what the player holds, and media_kit's `playlist-shuffle` physically
reorders mpv's playlist while just_audio keeps the old order, so the song
reported as playing was not the song heard. Instead the logical queue is
always the play order, so the Queue shows the real order and next/previous
step by one. Turning shuffle on moves the current occurrence to index 0
without restarting it or resetting its playback position, then shuffles every
other occurrence, including played songs and deferred head/tail entries, with
`shuffledFromStart`. `_rearrangeQueue` retains the current native source and
materialises only the usual window; the remaining shuffled entries stay
deferred. Shuffle belongs to a queue, not to the app: `_newQueueModes`,
the single decision point for every new queue, takes the mode from the action
that started it, and `_listQueue` applies it. Entity Shuffle (and Android Auto’s Shuffle liked) supplies its
play order with the optional `originalOrder` of the unshuffled IDs and turns
shuffle on, including its persisted toggle state; the handler preserves the
supplied order and never shuffles it twice. Every other start (Play, a song
tap, Play now, search, radio and mixes, share and deep links) plays in order
with shuffle off, whatever the previous queue's mode was (a mix start that
keeps the current song as the new queue included). A replacement announces its
mode in the same broadcast that first carries the new queue. Reloads of the
current queue (`inPlayOrder`: recovery and failover) and queue edits (Add to
queue, Play next, batched and radio appends) keep the mode they have, and
clearing the queue ends it. A failed radio or mix start restores the previous
queue with its mode (the saved play order stands in for the lost unshuffled
order). The toggle (queue header, desktop mini player, MPRIS, SMTC,
`toggleShuffle`) is unchanged and acts on the current queue at any time. The
unshuffled order is kept in `_originalOrder`. Android Auto’s Shuffle liked projection passes
the same original order through the row-loading adapter. It is reconciled with edits
(`reconcileOriginalRanks`: songs matched by occurrence, a song played next
lands after the current song, appended songs go last, removed songs drop).
Play Next records successful insertions at the current song's unshuffled
position before repeated song IDs can be mistaken for earlier occurrences.
Turning shuffle off restores that order around the current song without
interrupting it (`_rearrangeQueue`). If a native rearrangement times out, the
handler restores the captured queue/current occurrence and rolls back shuffle
mode and original ranks; the resulting state is still persisted and emitted.
Schema v88 saves each queue row's
unshuffled position in `play_queue_items.original_order` next to its play
position, so a shuffled queue restores in the order it was playing; a queue
saved by an older build (shuffle on, no original order) keeps its history and
current song and shuffles the rest. Repeat-all completion, forward Next at the
end, and Play on a completed shuffled queue share one next-pass operation. It
uses the existing shuffle helper and queue rearrangement, retains original
ranks and every occurrence, and chooses a first song different from the one
that just ended whenever another song exists. A random draw matching the old
order is changed when an alternative is available (a two-song queue has only
one order with a different starting song). Paused Next keeps playback paused.
Normal crossfades can start the next shuffled pass when the whole queue fits
the player; their outgoing occurrence stays last so a failed prewarm still
stops at the correct boundary. Released-window and Smart-mode wraps continue
through completion and navigation. Remote rows keep
their own row whenever a materialised song returns to the tail (reorders,
deferred ranges, far jumps, seek recovery, crossfade deck sync): the
handler remembers the rows of materialised remote songs instead of re-reading
their ids, which would drop them or swap in a matched local song.

Every native queue edit runs under a timeout, including single removals and
moves. Native index/playback events wait until a queue edit's Dart mirror agrees with
the native sequence, so an insertion cannot temporarily publish another song.
Song-scoped state is refreshed when the mirror commits. A timeout rebuilds both
players, leaving the active one empty, so queue edits reload the materialised
queue into the rebuilt player at the same
song, position and play state before the edit reports its failure, keeping
later edits in the lane consistent. Songs past the release window go back to
the tail. An edit the Dart queue applied first (remove, move) stays applied;
an insert that timed out is not applied.

Seek requests retain their target, selected queue occurrence and generation
through source loading. `PlaybackSnapshot.pendingSeekPosition` keeps all seek
controls at the requested target until settlement or failure; slider gestures
preview locally and commit once on release, including the compact desktop Mini
Player. New requests supersede older requests. Track selection, queue replacement
and account reset cancel them; edits to the same selected occurrence update its
index. Play/Pause intent is independent of temporary native loading states and
survives seeking, including commands issued while recovery is in progress.

Native seeks share the queue mutation lane. Desktop retains the four-second
control deadline. Mobile starts with the same deadline but extends while body
bytes (including independent range fetches) or native buffer growth arrive during
loading/buffering: eight seconds without progress ends the extension, with a
45-second absolute cap. Range bytes are deadline evidence only and never inflate
the contiguous cached-playable extent. A stuck call retires its player before
later operations can touch the engine, then reloads the queue using the existing
load/reset deadlines. A superseding seek cancels the old progress wait and
releases the queue lane, including for a new target in the same song; it keeps
the engine and lock cache without bypass, recovery or a reload anomaly. Load
generation changes still retire the old engine. A genuine timeout cancels the
retired player's current lock-cache download and ranges before its native Stop
or the bypass reload, so a hung Stop cannot keep those connections alive.
Retirement also removes that source's progress subscription, cache activity and
received-byte tracking, so the current song cannot retain a stale caching status.
Listener callbacks from retired players are rejected. Settlement probes are
scoped to the current request and confirm both forward and backward seeks within two seconds
of the target. While a backend waits for data its processing state can flap
between ready and buffering several times a second, so settlement rests on the
native position: a playing request is settled once the position advances from
the target, a paused one once it has held the target for 300 ms. Native
buffering may probe several byte ranges before producing a packet, so it counts
as activity until the settlement deadline. Desktop seek settlement uses a fixed
25-second deadline
(`NavisPlaybackTimeouts.desktopSeekSettle`) for every probe, including the
probe after recovery. Neither mpv download activity, independent sidecar bytes
nor decoded buffer growth extends that deadline. Linear downloads can continue
while a seek is stuck, so they cannot establish seek progress. The existing
near-target, advancing/paused settlement, missed-target, no-progress and
cache-complete rules can still end a probe earlier. Two stuck buffering probes
therefore consume about 50 seconds of settlement time, plus the existing bounded
native control/source reload work, instead of 45 + 45 seconds.

Fast Seeking uses the same settlement probe with a three-second
`NavisPlaybackTimeouts.fastSeekGuard` deadline for its first native attempt.
The guarded native probe returns immediately on a completed sidecar so recovery
can use the local original. Settlement of an active bridge keeps that bridge
until the next explicit seek or play. Bridge failures fall through to ordinary seek recovery
silently. The existing seek token, queue lane, requested play/pause state and
seek/anomaly trace remain authoritative.

Native song loads and mobile seek probes reuse `_PlaybackProgressDeadline`.
Android/iOS retain native `bufferedPosition` growth and received lock-cache
byte events, including sub-percent and unknown-length transfers. Desktop loads
starting at position zero may extend using the sidecar's in-memory received byte
counter: downloading linearly is useful progress there. Desktop loads at a seek
offset retain their fixed native load deadline while the same 250 ms loop
continues checking cancellation. mpv input-rate APIs and sampling
are absent. Progress only extends loading/buffering, with an eight-second idle
window (`progressIdle`) and 45-second cap (`seekProgress`). No received bytes
still means a 12-second native load deadline. Sidecar bytes prove server
progress, not player progress: a wedged desktop demuxer with a trickling server
can stay alive until the bounded 45-second cold-start cap.

Native queue loads check progress every 250 ms while awaiting the existing
operation future. A pending seek for the loading song preserves this extension:
it waits behind the active queue apply without changing its load generation or
operation token, then seeks once loading/filling finishes. Even rapid same-song
seeks retain the selected song; older seek requests are superseded. A cold
native load may publish no buffer or mpv input estimate, so excluding the
sidecar previously caused a 12-second queue-apply timeout, next-song failover,
and cancellation of the waiting seek. Other lane backlog retains the original
load deadline. If a desktop cold load times out with a same-song seek pending,
the existing phase-one source fallback prepares a fresh source and reloads once
at that target on the rebuilt player. AudioSource objects cannot be transferred
from the retired player: its asynchronous disposal clears their attachments.
This cold retry has the existing 45-second `seekProgress` budget, including
silent-body waits, with no second extension; ordinary seek recovery loads keep
the 12-second deadline. Source readiness follows the active same-song load's
bounded lifetime rather than expiring during it. A transcode retry opens the
server offset directly, and settlement verifies that load without reopening it.
A completed-cache fallback remains available if that retry does not settle.
A failed retry uses the ordinary queue-load failover; the final failed occurrence
remains queued and reloadable by Play. A new selection/queue or
Stop retires a superseded load on the next check. Controls, queue edits and radio
keep fixed timeouts; failures report actual elapsed time. When the desktop
sidecar completes first, settlement stops and existing recovery reloads from it.
Each unsuccessful probe records
`reason`, `elapsedMs`, `positionMs`, `bufferedMs`, `processingState` and `playing`
in the seek's `unsettled` diagnostics. Each current request permits one recovery
attempt, plus a reload from a sidecar file that completes during it. An
exhausted request on a dead source uses the existing failed-song
failover, preserving latest Play/Pause intent and queue; a song whose position
still advances keeps playing quietly. Android takes the same failover when the
failed seek reload left the player empty (a timed-out reload rebuilds an empty
player): the load failure keeps the loading song instead of clearing it, so the
failover or Play can act on it (#203). With no successor it stops quietly (pause
and stop each bounded by the reset timeout, so a stuck native stop cannot park
the seek lane) and marks the source failed so Play reloads it. Automatic
failovers (seek, stall, queue-load and a song that completes far short of
its duration) share a cap of two songs in a row: until
a song advances for five seconds (`healthyPlayback`, from the position stream)
or the user selects a song (Play, skip, queue item, new queue; natural
advances never reset it), the next failure stops quietly on the current song
instead of skipping further. A seek that was waiting on a load ending in such a
stop fails at once, and seek source readiness never waits longer than
`seekProgress` in total. A quiet stop leaves the player without sources, so the
background tail release skips it until Play reloads the queue. Advance is measured on the
backend's own position on desktop, never the interpolated clock, so a backend
stuck in `ready` neither clears the cap nor counts as alive. A completion far
short of the duration counts as a failed stream only for a song that never
played for `healthyPlayback`. A stalled remote song gets one stream retry
(resume at its position); a second cut skips it. That bound renews with the
same signal: the retry resets the play counter, and once the song has then
advanced for `healthyPlayback` the retry is available again, so two cuts a
minute apart both resume. A source that fails again within `healthyPlayback`
of a retry is skipped. A native loop (Repeat One) reported as an autoAdvance
discontinuity on the same index starts a new occurrence, so play time from the
previous loop counts toward neither the new loop's healthy play nor its
premature-end check; a source that keeps failing but plays `healthyPlayback`
each cycle still renews its retry, which Repeat One accepts as endless. A song
left mid-way as an offset (transcode) stream has its queue entry repaired as an
ordinary queue edit once playback moves on: a fresh offset-free source is
inserted behind the old one and the old one removed (never the current song),
in FIFO order with user edits, so a later Previous, wrap or crossfade starts it
at 0. Landing or handing over onto an entry that beat its repair reopens it from
the start, and a crossfade is not started into one. If the final pause or stop times out, the player
is replaced through the timeout-recovery path so Play reloads on a fresh one.
Play during the final bounded halt records intent and re-arms the same song at
its retained position after shutdown; a later Pause cancels that resume. A
current seek reloads the still-selected failed source at its newer target after
shutdown, using the latest Play/Pause intent. It prefers a completed local copy
and otherwise uses the existing original/offset rebuild and landing path. An
older halt cannot mark a newer selection failed. While recovery still owns
that occurrence, a timed-out halt finishes only on the retired player. Native timeout recovery and failed seeks log
diagnostics without emitting user notices; automatic recovery needs no user
action. Mobile exhausted requests suppress automatic stream retries until
another explicit transport/selection request, or until the song has played on
normally for `healthyPlayback` (five seconds by default) past where the seek
failed, preventing a failed seek from later restarting or skipping the song
without leaving a later, unrelated
stall unrecovered. This suppression uses position distance past the failed seek;
failover renewal separately counts ready backend advancement as described above.
Diagnostics expose `seek` generation,
requested position, pending flag, stage, outcome and recovery count, with a bounded
`seekEvents` history. On desktop a load's initial position is applied by mpv
itself: the adapter registers a media_kit `on_load` hook that sets mpv's `start`
option for the entry being loaded (media_kit's `on_unload` hook resets it), so
playback begins at the position and nothing from the start of the song is
heard first. libmpv rejects a `seek` sent after `start-file` but before the
file has loaded, and media_kit only logs that error, so retained seeks wait for
mpv's own playback initialization (its `seeking` property, or a native
duration), not media_kit's buffering flag, which `open()` resets to false
before the file loads. Retained positions survive opening and duration events
in either order, including progressive streams that become playable before
native duration is known; one already reached natively is not seeked again.
An indexed jump resets this readiness and replaces the pending position before
loading the entry. A zero position accompanying the jump needs no native seek,
since the entry starts at zero; non-zero positions wait for the new entry's
initialization or duration event, rather than the previous cached duration.
Seeks on the current entry without a jump keep their existing behavior.
media_kit's 5 s `network-timeout` is raised to 60 s, above the handler's own
deadlines, so a server that prepares the file before its first byte does not
fail the stream, and its on-disk demuxer cache, which libmpv cannot create
without a cache directory, is turned off. Calls just_audio routes to a player
after a stop retired it are ignored instead of raising media_kit's disposed
assertion. media_kit forwards libmpv decoder error lines as player errors;
"Error decoding audio" (a FLAC frame damaged where a seek landed) is one libmpv
recovers from by skipping the frame, so the adapter only logs it. Failing the
source on it made just_audio dispose a player that was still playing, and the
seek ended with playback stopped. Native position events confirm
landing and the native `seeking` flag keeps an unfinished paused seek buffering;
an interpolated clock cannot certify stalled decoding. The MP3 demuxer's
`usetoc=1` option enables HTTP seeks using its table of contents rather than
building an index by reading from the beginning. It is appended to the existing
native option list without changing protocol restrictions or source quality.
Credential-free
`native.mediaKitTransport` observations expose native playing/buffering/position
seeking and pending initial positions. Completions cannot clear newer positions.

A seek that does not land on a remote stream, a seek that keeps buffering and
a stalled remote stream are recovered by reloading the whole logical queue at
the current song and position (`_rebuildQueueForSeekRecovery`); when the
desktop sidecar file for the current song is complete, that song is loaded
from the file instead of the stream. The current song is reloaded paused,
corrected to the position if the backend ignored its initial position, and
only then resumed according to the latest Play/Pause intent, all before the
rest of the queue is restored, so it is never heard from the start of the song
while a long queue refills. If its independent download is at least
half complete and still progressing, an explicit seek may wait up to the load
deadline for the completed file before falling back to the stream. Three seconds
without download progress ends that wait. Partial files are never loaded.
Either way every queued song, the
deferred head and tail and the user's repeat mode are kept. Recovery cancels a
crossfade in progress and runs as navigation work, so queue edits already
waiting (an artist's next albums) apply first and the queue is captured after
them; the queue counts as loading only once the reload starts, so waiting
behind queue work or a slow database read never stops refills or fades. The
rest of the queue is restored as fill work submitted from inside the
recovery, so an edit made meanwhile applies to the restored queue. Once the
current song is reloaded the rest is always restored and the load completed,
even if a newer seek or Play/Pause command arrives. Position corrections yield
to a newer seek; a current seek resumes according to the latest Play/Pause intent.
When the song cannot be reloaded (a
stream that times out again leaves both players rebuilt empty) the queue
lists are put back rather than left cut down to that song, and the stall
path then skips to the next song by its logical index. A recovery while a
queue replacement is still filling (the player and the queue lists hold only
part of the queue) reads the pending queue's rows before it cancels the fill;
when they cannot all be read, the fill keeps running and nothing is reloaded.
Whatever happens afterwards, the whole pending queue is put back, with the
songs around the current one as deferred entries, so a recovery never leaves
the queue cut down to the song that stalled. Diagnostics record the outcome
`reloaded` only when the player was rebuilt (otherwise `notRebuilt`). Navigation to a song
the player should hold rebuilds the player around it, like a far jump, when
the player no longer holds the materialised queue.

The queue lane (`NavisSupersedingLane`) has five kinds of work. Replacements
supersede everything; navigation cancels replacements, fills and idle work
but lets queued edits finish first; edits (add, play next, remove, reorder,
merges, alias updates) run in FIFO order and are never silently dropped;
fills (the second phase of a restore or seek recovery) run right after the
active work, ahead of waiting commands, and cancel nothing, so an edit made
while the first song loads applies to the whole queue (a replacement or
navigation still cancels a waiting fill); idle work (tail releases) runs only
on an empty lane. An edit that finds a load
still in progress goes to the back of the lane, once for each load: a second
Next pressed meanwhile is a new one, and rebuilds the queue as it was shown.
Later edits that reach
the front first follow it, so edits apply in the order they were made. A
removal, move or insert keeps to its song or place when the load leaves out
songs that cannot play, also behind other open edits unless one of them is a
merge, a shuffle or a Play Next (`_askedRows`). An edit a replacement discards completes with `OperationCancelledException`
rather than success; callers treat that as superseded, not as an error.
Edits apply one batched native
call where possible, fall back to per-song inserts only when a batch fails,
and coalesce their queue save (at most 2 s); navigation keeps a pending
coalesced save, so an edit followed at once by a skip is still persisted. A successful native call made by
an edit is always committed even if a newer command superseded it, so the
Dart queue never diverges from the player. Lane work always runs in the zone
the lane was created in, never the submitter's: drift routes a zone's
database calls to an open transaction, so work started from inside one would
keep using it after it closed.

A navigation holds the lane while its native seek is unanswered. Android answers
it only once the song is ready, and never for a song that fails, so the wait
(`_seekPlayerToIndex`) also ends on the player's error and, 250 ms after the
command was superseded, on the newer command (the grace keeps quick presses at
one native seek). A stream that fails there gets the same recovery as one that
fails while playing: retry, wait for the network, skip. A file has no recovery
and is shown stopped. A failure that arrives while another recovery or a user
seek is busy is held and run when that ends, so a failed skip never stays
"playing" over an idle player. Adding songs to an ended queue is no navigation:
once the rows are listed the player is sent to the first one, unawaited and
with no time limit, and the edit lane is free. From there a stalling or failing
stream is the stall watchdog's and recovery's, as at a gapless change, a failed
file is shown stopped as on Play of an ended queue, and a tap or skip is an
ordinary navigation. The add owns that step, so the queue does not also continue
into the new rows by itself. While the seek is unanswered a later add starts
nothing and Play next goes behind that row; a tap, skip or Pause made meanwhile
wins.

Song identity aliases (`applySongIdentityAliases`) take effect at once and
the queue catches up as an edit nobody waits for, which saves the queue with
the coalesced save. Sync calls it from inside the hydration transaction,
just before `remapSongIdentity` rewrites the rows (including the saved
queue's); waiting there for queue work deadlocked the database and the queue
lane whenever the lane held work that read the database, or the edit's own
save. Deferred songs are read by canonical id, so a song remapped before the
queue caught up still resolves. Rows a running fill (or the iOS preloaded next
song) read before the relink are read again once the relink has deleted them,
and a fill row whose lookup fails is looked up again through the stored renames,
because a relink can commit before the player is told of it. A relink of remote
copies (`relinkExternalCopies`) reads, tells the player and renames in one
transaction, so no rename can land between what it read and what it says.
The system queue keeps the radio station while radio plays.

The newest rename of a song id wins: renaming B back to A drops A's own older
rename, in the player and in the stored row, which first points older renames
that meant A (an id the server now gives to another song) at where A's song
went. Cycles stored by older versions
are broken when read (`getAliases`, `resolveCanonicalId`): the id with the only
live, not server-deleted song row is the current one, and with none or several
the cycle renames nothing. `getAliasesFor` answers the end of a rename chain,
never a half-way id, because the player takes each answer as the newest.

Phase 2 resolves sources concurrently within a batch (8 songs first, then 64)
and applies each batch with one `addAudioSources`/`insertAudioSources` call:
every native insert re-sends the whole (identity) shuffle order and rebuilds the player
sequence, so per-song inserts were quadratic in queue length. Songs after the
selection are appended before the prefix is inserted, so the next track is
ready for gapless playback first. The handler subscribes to just_audio's
shuffle and loop streams with `distinct()`: they are derived from the sequence
state and otherwise re-emit on every insert, each queueing a full queue-state
write. `GET /v1/playback/status` reports `queueFill` stage timings,
`playerSequenceLength`, and persistence-lane counts (`persistence`,
`slowPersistence`) without song identities. On desktop, media_kit/libmpv still
cost roughly linear time per inserted child; the released window keeps that
cost to the materialised part of a queue.

A saved queue of any length is loaded the same way: the
current song is prepared at its saved position first, and the rest is filled
in the queue lane, so media-session Play does not wait for every source. When
the current song has no playable source, the next one that has (wrapping at the
end) starts from its beginning. A prepare without Play does not move on from a
song that only cannot play for now: the saved row and position stay, and Play
goes on from there once the song can play. A song that only cannot play for now (offline,
no session) is never dropped by loading a queue again (restore, far jump, seek
recovery, output switch, player timeout): the load stops there on that side, and the song waits in the deferred
head or tail with every song beyond it, as in a release. The end of a song, Next
and Previous pass over such songs to the next one that can play and rebuild the
player around it (from the top with Repeat All); a tap on one fails and the
playing song goes on. Removing the playing song in front of them goes on the
same way, or stays paused on the next row. Removing the playing last song stops
on the one before it, or goes on at the top with Repeat All; left to itself
every platform's player does something else. The player is emptied for both, so
a Play pressed meanwhile never starts the removed song. With none left the queue ends there quietly, and goes on
once a release finds them playable, for as long as a station waits for the
network (`radioRecovery`, 10 minutes, counted again from an edit) and not after
another app took the sound for good; from then on only Play, or a song added
where the queue goes on, starts it. Play on an ended queue goes on
after the last song or, with nothing there that can play, starts again from
the first song that can. With no such song at all it ends paused. Moving or adding one next to the playing
song, or a song past one, cuts the player around the playing song instead of
loading it; one added at the end waits in the tail. A move that finds a song on
its way gone counts its rows again and still happens; an edit the player does
not take in time fails and changes nothing. Whether there is a queue
is asked of the whole list (`_hasQueue`): the player may hold none of it. A
new queue still leaves such songs out, so it plays gapless, and a song that is
gone for good leaves any queue, shown at once. A downloaded song the server
lost is not gone while its file is only out of reach (`mayForget`: a user
folder whose drive is away): it waits like an offline one. When that song is
the current one, Play passes over it to the next playable song; it stays queued
with its download record, and the saved place moves with what plays.
A batch the player
refuses leaves the listed queue, but a desktop keeps it stored until the songs
are next saved (an edit, Shuffle, a gone song). Only when no song can play does the queue stay listed at its
saved place and Play fall back to recent songs. A tap, Next or Previous made
while Play, a seek or Android Auto still prepares the queue wins: that
preparation stands back for it. Preparing Resume Queue leaves a queue the
player already holds alone, playing or paused, and pauses one that has ended.
The last Play or Pause pressed
while it loads decides whether it plays: the restore itself never pauses it
afterwards. A startup, deferred-retry or post-radio restore timeout keeps the
saved queue instead of deleting it. Radio Stop returns after stopping the stream; its
background restore and the restore after a terminal radio failure share this
preservation policy. Stopping radio, or a terminal radio failure, restores the
previous queue paused, including when the initial station source load fails,
exactly like startup restore: it never resumes playback on its own, only for a
Play pressed since.
This is intended (owner decision 2026-10-09), not a gap to close. Before releasing the lane it cancels the restore token,
retires its load generation, and replaces the native player, so a late native
load or its inner deadline cannot change a newer selection.
Permanent-download pruning and orphan rolling-file cleanup still run before
readiness because they guard partial-file ownership.

On Android and Apple platforms audio_service is given
`RealTimeProjectionAudioHandler` (real-time projection on Android and iOS;
macOS below), a `CompositeAudioHandler` around the real
handler; the app itself keeps the unwrapped handler. The app, lyrics and
seeking use track time with a separate speed, but Bluetooth AVRCP has no rate
field and many head units, headphones and lock screens tick at 1×. The
projection therefore publishes position, buffered position and duration
divided by the speed, reports 1×, and multiplies system seek requests back to
track time. At 1× it forwards values unchanged, and metadata is republished
only when the item or speed changes. The projection also publishes the system
queue as a window of about 100 songs around the current one, republished only
when those songs change, and maps system queue indices (`skipToQueueItem`,
`removeQueueItemAt`, `insertQueueItem`, `playbackState.queueIndex`) to the full
queue. audio_service sends the whole list over the platform channel on every
queue change, and on Android the platform thread is the UI thread. Linux MPRIS
keeps the spec's track-time
Position and publishes Rate on every speed change. Interface-specific property
descriptors generate MPRIS introspection and individual/bulk reads; method and
property-write dispatch remain separate. Windows SMTC has no rate,
so `WindowsSmtcBridge` publishes its timeline in real listening time and
converts SMTC seek and skip requests back to track time.

On macOS the projection is constructed with `projectTime: false`:
MediaPlayer's Now Playing info has a native playback rate and extrapolates the
elapsed time itself, so position, buffered position, duration and seeks stay
in track time and the real speed is published (the vendored audio_service
plugin sends `PlaybackRate` as the speed while playing and 0 when paused, and
`DefaultPlaybackRate` as 1.0). The queue window, system art and the
`navisServiceRecreated` republish behave the same with either value.

A scrobble and play-history session belongs to the playing queue entry: songs
inserted, released, or moved before it shift its index without starting a new
session, and neither does refreshing its metadata in place. Disposing the
scrobble service disables timer scheduling before cancellation; in-flight
flushes and database timer-sync results cannot recreate timers afterwards.

Queue replacement prefetches lyrics only for the selected song and the next
two; batched artist admits prefetch none. `lyricsProvider` watches just the playing item's lookup metadata, so a
track change or artwork re-emit does not re-run every cached lookup.

Each selection keeps a bounded, redacted startup timeline in the handler. A
remote Search selection starts it before provisional database writes. The
handler then records source resolution, selected-source apply, player readiness,
and the first advancing position. `GET /v1/playback/status` exposes the latest
16 attempts as `startupAttempts` for authenticated diagnostics; those entries
contain elapsed milliseconds and source kind but no song ID, title, or URL.

The handler owns audio-session interruptions and noisy-route pauses; all native
players disable just_audio automatic interruption handling. An interruption
resumes only if its captured transport generation is still current, so a user
Pause or new selection during it is retained. An interruption that iOS ends
without `shouldResume` (reported as type `unknown`) pauses instead, which also
drops a pending focus retry. System media-button toggles also
use the interrupted play intent, so Pause during focus loss cannot become Play.
On Android only the headset button and the play/pause key toggle; the explicit
Play and Pause media keys call `play()` and `pause()`.
Ducking and volume restoration have the same handler owner.

Playback commands use prioritized intent. Play and pause bypass seek and queue
fill work, seeks are last-write-wins, and later seeks, skips, selections, or
pauses invalidate stale recovery so it cannot resume playback afterward.
Rapid manual Next/Previous requests update a handler-owned desired queue index
from the previous desired index. The queue mutation lane stays owned by one
handler for its lifetime and retains at most one pending replacement, so
cancelled queue work cannot overlap a newer queue mutation on the same player.
During lazy queue fill, manual navigation prepares the requested logical entry
first and then resumes filling the rest. Queue fill tracks the selected entry
by occurrence, so repeated song IDs keep the intended queue position. When
`just_audio` ignores an indexed seek during loading, the handler reloads the
complete source list at the requested index. The desktop adapter's `seek`
returns when mpv accepts the jump, but media_kit reports the new index from a
later property event, so `_seekPlayerToIndex` waits for the first
`currentIndexStream` change (a quarter of the control timeout at most) before
the handler checks the index. Without that wait every desktop skip looked like
an ignored seek and rebuilt the queue in a new player (#509). The snapshot exposes
`pendingQueueIndex` until that transition is confirmed. Desktop sidecar cache
attempts use separate HTTP clients and partial files; cancellation closes the
old client before a new attempt can publish the same cache path.
Transport persistence is coalesced in the background. Queue and position writes
use one ordered persistence chain, so an older delayed position write cannot
commit after a newer queue replacement. Desktop engines repeat the current
index with every position and buffer report, so there an index event asks for a
save only when the row, or the position of a paused song, differs from the one
last asked for (`_requestedPlace`), and never restarts a pending one: a new row
is saved about 250 ms after it changed, once (#1556). If that write fails, the
15 s periodic save brings the row. A save writes only the place while the
stored songs are the listed ones (`_savedQueueIds`), and the songs with it
otherwise, always the whole list with its deferred head and tail. On desktop
the place is written only while it is known (`_placeKnown`). While a song or
queue loads, or after a load was stopped or failed, the stored row and position
stay; when the songs are written meanwhile, the stored song keeps its place if
it is the one loading or is in the new list once, else it is the loading row at
0. A song a sync removed from the stored list moves the row with it.
`_savePlaceBeforeLoad` saves the song that was heard before a load, a station or
an output switch hides it, without holding that back. Every
normal way out of the app waits up to two seconds for
`savePlaybackNowProvider` (`NavisAudioHandler.savePlaybackNow`) first: closing
the window, a desktop update that quits, and
`AppLifecycleListener.onExitRequested` (Cmd+Q, Dock > Quit); hiding the window
on macOS starts it without waiting. A Windows sign-out or a kill gets no such
save and keeps the last one.
The exit step (`beforeExitProvider`) runs, beside that save and under the same
two-second limit, the setting writes still waiting on a debounce
(`pendingSavesProvider`: Playback settings, desktop volume, speed and pitch).
An owner adds its write when it starts its timer and removes it when the write
has ended. The Playback settings exit write stores the row only and does not
reconfigure the player.
The accepted logical queue is saved after the selected source loads, before
background playlist fill completes. On cold start, the retained server session
and the first connectivity event (bounded by `audioBootstrapConnectivityWait`)
are both awaited before the
audio handler restores the queue; remote sources are not misclassified as
unavailable while credentials load, nor as offline because the connectivity
stream has not emitted yet. This matters on Android, where the media service
starts the handler before the gated UI subscribes to connectivity. If the
current song still has no source (offline without a cached copy, or no
session), the restore is deferred (`queueRestoreOutcome: deferred_auth`, with
the resolver's reason in `queueRestoreDeferredReason`) and the saved queue is
kept. A saved song the server lost (`server_deleted_at`) and no download can
play is not such a case: `_goneSongIds` leaves it out before anything is listed
or loaded, whatever the queue's length, and the restore starts at the current
song or the next one left (from its beginning). Listing at startup only asks
which songs are downloaded; the load also opens those files and leaves out a
download only when its file is really gone. The next save writes the shorter
queue. Android Auto playlists and `_replaceQueueFromIds` leave such songs out
by the same rule; if the download lookup fails, everything is kept.
`_replaceQueueFromIds` also leaves out another server's songs without a
download (`_unreachableSongIds`); those are not lost, only that load skips them.
`watchRecentlyPlayedSongs`, the fallback when no queue is left, shows a song the
server lost only with a complete download. `DeferredQueueRestoreController`, kept alive by the app shell, calls
`retryDeferredQueueRestore()` whenever the handler or the Subsonic client
appears; the client is rebuilt on credential and network-type changes. The
retry restores paused, runs as queue-lane edit work that never supersedes a
command, is cancelled by any later queue command, and is skipped once the
user has a queue, radio or a loading selection (a user queue command marks the
deferred restore `superseded`). A Play that finds the queue empty waits for an
in-flight retry instead of restoring twice. `queueRestoreRetries` counts
retries that ran. A seek beyond the downloaded part of an Android
lock-cached song is native when the origin answered the download with byte-range
support (`LockCachingAudioSource.originSupportsRangeRequests`, a Navis addition
to the vendored just_audio; `lockCacheOriginRanges` gives both seek planners the
writer's answer for a repeat occurrence too): the source fetches that range itself. A linear
origin, such as a Navidrome transcode on a transcode-cache miss (`200`,
`Accept-Ranges: none`), makes the source serve every request from the start of
the song, and ExoPlayer treats a stream of unknown length as unseekable, so a
native seek (even within the buffered part) or a direct-stream reload played
the song from the beginning while the seek bar held the target. Such a seek
(other than to the first second) waits while the lock-cache download
grows (it runs faster than playback; up to `seekProgress`, three seconds without
growth ends it) and then reloads the song from the completed file at the target;
if the file is not complete the seek fails and playback continues where it was.

**Transcode-offset seeking (1.5.1).** On a slow link that wait took 10-25 s or
more, and desktop seeked a transcode linearly. When the server advertises the
OpenSubsonic `transcodeOffset` extension (`ServerCapabilities.supportsTranscodeOffset`,
read from the capabilities stored at login and exposed as
`PlaybackSourceResolver.supportsTranscodeOffset`), a seek reopens `stream.view`
with `timeOffset=<whole seconds>` so the server starts transcoding at the target
(`SubsonicApiClient.streamUrl(timeOffsetSeconds:)`; never sent with
`estimateContentLength`). `_shouldSeekViaTranscodeOffset` selects it for a
remote transcode (`transcodingApplied`, never original quality) when no
completed cache file exists and the stream cannot seek natively: an Android
lock-cache origin without ranges, a desktop direct stream, or a stream already
opened at an offset (it is linear too, so every seek on it reopens it). Seeks
under a second on a stream without an offset stay native. `_seekViaTranscodeOffset`
floors the target to whole seconds (clamped to the last second of the song, so
the audio can start up to a second early), then reuses the seek-recovery reload
(`_rebuildQueueForSeekRecovery` -> `_replaceQueuePhase1`, with `transcodeOffset`
for the start song only). A target under a second reloads the normal stream from
zero. A newer seek that arrives before the reload stops the playing song drops
that reload, so there is one reload at the latest target. If the offset reload
fails, the cache-wait and completed-file path above applies as before. The seek
trace records `path: transcodeOffset` and diagnostics expose `positionOffsetMs`.

The offset stream reports time from zero. There is one translation layer, in
the vendored just_audio `AudioPlayer`: `IndexedAudioSource.positionOffset`
(including URI and adopted stream sources; also `AudioSource.uri(positionOffset:)`,
carried by `ResolvedPlaybackSource.positionOffset`
and both `asAudioSource` variants) is added to `updatePosition`,
`bufferedPosition` and a non-null `duration` where a platform event becomes a
`PlaybackEvent`, and subtracted from `seek` positions and the load's initial
position. Every position consumer (position streams, persistence, scrobbling,
lyrics, media sessions, crossfade, the desktop seek settlement) therefore sees
song time unchanged, and an auto-advance to an item without an offset reads
from its own zero. The offset source is a `directStream` that is never lock-cached
and never feeds rolling-cache bytes. On desktop `ResolvedPlaybackSource.sidecarStreamUri`
keeps the sidecar on the full non-offset URI (a file starting at the offset must
never be stored as the whole song) and the provisional item of a reload no longer
cancels the download of the same song. On Android the original lock-cache
download keeps filling its file (carried as the offset source's `cachedFilePath`);
once it completes, the next seek reloads from the file instead of an offset.
Landing on an offset song from the start (Previous, a queue tap, replaying a
finished single-song queue) and a native loop (repeat one, or repeat all over one
song) that restarts the stream at its offset reload the song from zero without one.
A seek lands up to one second before the target because `timeOffset` is whole
seconds and the stream is linear.

**Seek while dragging.** The four position sliders share `SeekDragPreview`.
Movement restarts a 250 ms timer; a rest calls `previewSeek` without awaiting it
or publishing preview state. Release still commits exactly one ordinary seek.
Disposal and song/queue-occurrence changes clear both the timer and the preview.
A change under a held drag also drops the gesture (`SeekDragPreview.drop`): its
later moves and its release do nothing, so the next song is never seeked by the
last one's drag.
Keyboard, accessibility, lyrics and OS seek commands retain their existing path.

`_seekPlan` and `_seekOffset` share the offset eligibility, Fast Seeking guard,
slow-link decision and whole-second clamping between preview and commit. Only
an immediate offset or bridge plan pre-opens; native, cached, offline and
complete-local plans open nothing. `PlaybackSourceResolver.resolveForSong`
continues to enforce streaming permission (cellular included) and source priority.
One `SeekPreviewRequest` owns one GET, including pending response headers. A new
key force-closes the old client, cancels its subscription and releases its buffer
before resolving/opening its successor; previews take no transport or queue lane.
The body buffers at most 512 KiB, then pauses with backpressure. Unused previews
expire after 10 seconds and other transport intents cancel them immediately.

The key contains song ID, logical queue occurrence, session/representation
(format, bitrate and bridge) and offset second. Release can adopt a matching
preview when its target lies from zero through two seconds after that offset.
Resolution rechecks local availability and representation before adoption;
otherwise the normal seek path runs. Authentication salts vary per URI, so they
are not representation identity. The adopted `StreamAudioSource` serves the
buffered prefix and the same remaining body through just_audio's existing proxy,
with the original metadata and song-time offset. `IndexedAudioSource` carries
that offset for URI and stream sources alike. Proxy cancellation/source disposal
closes that request's adopted response too. A native probe or retry opens a fresh
GET of the same offset URI; finished retries leave the ownership set immediately,
and source disposal closes every active request and drops its owner reference.
Requests after disposal return a failed Future. The vendored player keeps
registry entries of removed stream sources until player disposal (upstream
behavior); a disposed preview shell holds no owner or body bytes, so each costs
only a small object. The proxy answers HTTP 404 for a route it no longer has,
and replaced idle platforms stop listening to the sequence.
Desktop preview and native playback share the existing desktop User-Agent;
mobile uses `AppConstants.userAgent` explicitly for both instead of platform
defaults.
Preview admission and adoption use the same desired queue occurrence. Mid-body
errors and EOF retain the normal
proxy/source failure path, including premature-transcode-end recovery.
Authenticated clone diagnostics expose `previewSeek` and `cancelSeekPreview`;
seek events record `previewAdopted` without publishing speculative position.

Fast-seek bridges reuse this offset transport and queue repair. Their
`bridgeFormat`/`bridgeBitRate` extras describe the heard Opus stream, while
`resolvedFormat`, `resolvedBitRate`, `resolvedSampleRate` and
`transcodingApplied` continue to describe the original for cache registration.
Now Playing prefers the bridge quality, shows the transcode icon and omits the
original sample rate. A bridge stays active when the original finishes
caching; the next seek uses the local file. A seek into the downloaded extent,
a new play/queue entry or a Repeat One loop removes bridge extras and returns
to lossless. Stream-error and stall recovery prefer a completed local original;
otherwise they reopen the bridge at the whole-second song offset without a
subsecond native seek into the linear stream. A rejected native guard seek still
attempts the bridge. If the bridge fails, recovery reloads the original without
an offset and reconciles the native playlist before ordinary seek recovery.
The Playback switch is available on Linux and Windows only. Its
`fastSeekingEnabled` value follows the existing settings/DAO/runtime-settings
layers, with a guarded `from105To106` migration adding
`app_settings.fast_seeking_enabled` with default true; schema 105 is unchanged.

Lock-cache seek recovery otherwise uses the same two-phase
queue model: load the active song as a direct stream at
the requested position, then restore the remaining logical queue in cancellable
batches. Completed-state Play restarts the queue only after the final prepared
item; it cannot restart a queue that is still filling. `loadingSongId`
acknowledges a selection before network startup ends. just_audio keeps
`playing` true after the last song ends, so the handler records the
transition into `completed` (when it is not continuing into unloaded songs)
and publishes playback as paused until Play, a seek or any other processing
state. The UI, headset button and system controls then show Play, and one
press restarts the queue. Only the transition counts, because the desktop
backend can keep reporting `completed` while a restarted song plays. ExoPlayer
reports a seek out of `completed` first as `completed` at the new index and
position 0; `_seekPlayerToIndex` notes that seek's target so
`_continueIntoDeferredTail` does not read the echo as that song ending and
skip it (#374). Another state, a second of progress or a newer transport
command retires the note.

The tracked desktop `just_audio_media_kit` adapter retires an old load waiter
when a new source replaces it. Its queue insertion moves the actual appended
index, keeping libmpv and just_audio playlist order aligned during rapid fill.

The adapter also prints every libmpv log event it receives. media_kit 1.2.6
accepts nothing quieter than `MPVLogLevel.error`, and it derives
`player.stream.error`, which fails a load, from those same error lines, so the
level cannot be lowered. An mpv `stream: Failed to open …` error quotes the full
direct-stream URL, including the replayable `t`/`s` token pair. `main()`
therefore runs the app inside `runWithCredentialRedactedPrint`
(`lib/src/utils/credential_redaction.dart`). Every `print` in the main isolate,
including the adapter's, `debugPrint`, and `AppLogger` output, has the values of
the `u`, `t`, `s`, `p`, and `apiKey` query parameters (literal, HTML-escaped,
percent-encoded, double percent-encoded, or bare `name=value` in text) replaced with `REDACTED` before it
reaches stdout or the system journal, in every build mode. Errors nothing
handled would otherwise be printed by the engine outside the zone, so
`PlatformDispatcher.instance.onError` is `reportUncaughtErrorRedacted`, which
prints them redacted with the engine's `Unhandled Exception:` wording.
`SubsonicLoggingInterceptor` redacts the
same parameter set from request logs. The zone covers console output only: code
that puts a URL into diagnostics responses or persisted records must still
reduce it itself, as `_diagnosticMediaReference` does. Native writes to stderr
and other isolates are outside the zone; libmpv leaves its own terminal output
off for embedding clients.

Other processes never receive a credential-bearing URL either. The stream URL
is not a `MediaItem` extra (audio_service copies every String extra into the
Android session metadata); the desktop sidecar cache keeps it in the handler.
Radio URLs likewise remain in handler-owned station state, including after
now-playing metadata refreshes; radio startup failure messages contain only
the stream host.
Cover art reaches the system as a local file: `PlaybackArtCache` caches the
current cover on Android, Linux and Windows (`artCacheFile` extra), MPRIS
publishes it as `file://` and SMTC loads it with `StorageFile`. The Windows
bridge publishes a local file URI; the Dart SMTC adapter converts it to a
backslash path (`StorageFile` rejects forward slashes with
`0x800700A1`) named for the image type (`typedSystemArtFile`: the cache names
every cover `.jpg`, and Windows picks the decoder by extension, so a PNG cover
showed no image); either mistake leaves the overlay without a cover. Windows
never receives an HTTP(S) thumbnail. Remote art without a cached song cover
(radio included) loads through `GuardedSystemArtworkLoader` and the shared
`coverArtCacheManagerProvider`, using the same feature-tagged key and headers
as `ExternalArtworkImage` for radio. The loader checks the current policy
before cache access and after completion; the file service checks dispatch
and redirects. External radio art requires `radio.nowPlaying` and the artwork
host's service, and master off permits no external requests. The bridge keeps
one artwork fetch active, coalesces pending changes to the latest item and
ignores completions superseded by a station, track, artwork or policy change.
Refused or failed loads retain text metadata with no thumbnail and are not
retried on every timeline tick. Unchanged title, artist, album and local
thumbnail do not invoke native metadata updates; playback and timeline writes
can repeat. A failed native apply remains retryable. Other media sessions may
publish credential-free radio artwork URLs (`uriCarriesCredentials`).
On Android, `RealTimeProjectionAudioHandler` maps
every credential-bearing `artUri` it publishes (metadata, the queue window,
browse, search and `getMediaItem` results) through `AndroidSystemArt` to
`content://<applicationId>.artwork/cover/<key>`, served read-only by the
exported `NavisArtworkProvider` from the same cache. Keys are the first 32 hex
characters of HMAC-SHA256 over the cover ID, with a random 32-byte per-install
secret persisted in app support storage and loaded before media-service setup.
The provider accepts exactly 32 lowercase hex characters, so other apps cannot
probe known cover IDs. Old cache filenames are ignored through a `navis_art_v2_` file prefix. Android
Auto can open these URIs from its own process. The content URI is published only once the cover
is an image file on disk: `AndroidSystemArt.forSystem` takes the item's
`artCacheFile` or `PlaybackArtCache.cachedPath`, requires that the file exists
and starts with a JPEG, PNG or WebP header (`PlaybackArtCache.isImageFile`,
a stat plus a 32-byte read on each publish), and adds `artCacheFile` to the
published item so audio_service decodes the bitmap. A missing path, an empty
string or a non-image file withholds the URI (and the bad `artCacheFile`), and
`cachedPath` drops an in-memory entry whose file has gone so the next fetch
rewrites it. `NavisAudioHandler._updateArtCacheFile` counts an
`artCacheFile` as present only while that file is an image, otherwise it
fetches again and re-emits the item (even at the same path) so the projection
republishes the bitmap. `PlaybackArtCache` reuses an existing cover file only
if it starts with an image signature (`looksLikeImagePayload`, the cover
transport's check, so an error page saved by an older build is downloaded
again; the transport itself already rejects non-image bodies). AVIF, HEIC and
TIFF covers are cached but never published to the system item (only JPEG, PNG,
GIF, WebP and BMP are); covers are requested at 512 px, so servers normally
return JPEG or PNG. Lists check each cover ID once per build. Until then the item has no art and the download starts. The
session bitmap is decoded with `AudioServiceConfig.artDownscaleWidth/Height`
of 256 (`AndroidSystemArt.artDownscaleSize`): audio_service halves sampling
only while the result stays at or above that size, so the 512 px covers Navis
fetches decode at 256 px (512 would leave them unscaled; a 768 px permanent
copy decodes at 384 px). A URI the
provider cannot open yet made audio_service store empty
`METADATA_KEY_ALBUM_ART`, and the following update with the bitmap kept the
same URI, which Bluetooth AVRCP (Android 14+) treats as unchanged and
Android Auto does not reload, so both stayed blank in 1.4.0; a change from
no art to art is shown by both. Browse lists wait up to 1.5 s for their
covers to download (six at a time); a cover not cached yet appears the next
time the list is shown, and queue entries show art once it has been cached.
Before any network fetch, `PlaybackArtCache` copies a downloaded song's cover
from the permanent artwork store (see Cache Flow), so downloaded music shows
its cover offline on every system surface. Both the copy and a download are
written to `<file>.part` and renamed when complete, so the provider and later
launches never use a partial file, and a download whose body stops arriving
for 30 s is abandoned. The app itself keeps the HTTP `artUri`.

The snapshot stored on the handler still receives every timeline update, but
the broadcast snapshot stream emits only structural changes. Linux MPRIS reads
position from `positionStream` and detects seek discontinuities there, including
while paused, emitting `Seeked` in track-time microseconds. A handler seek's
pending target suppresses intermediate timeline and snapshot jumps; clearing
that target at settlement emits one signal when the same track reached it.
Successive seeks remain independent without a debounce timer. Same-track checks
prevent track changes from being reported as seeks; MPRIS commands suppress
automatic detection while seeking and emit one explicit signal. Windows SMTC
coalesces routine timeline updates to about one per second and sends track
changes and seek discontinuities immediately. The Windows runner assigns `com.navis.app.navis` before Flutter
creates a window; the owned Rust adapter uses manual SMTC, retains and revokes
WinRT event tokens, converts incoming seek requests from 100 ns ticks to the
Dart stream's milliseconds, serializes complete state writes, and omits unusable
artwork while retaining text metadata. Interactive seek bars render `bufferStateStream` as a subtle
secondary track and ignore states keyed to another song. `PlaybackBufferState`
carries up to two ranges: `bufferedPosition`, contiguous from 0, and, after a
seek past the download, the player's own range `aheadStart` to `aheadEnd`
(drawn by `AheadRangeTrackShape`, which wraps the theme's track shape at the
three Slider sites, from the thumb on when the thumb is inside it). The first
range is the further of the player's buffered position and the locally playable
cached position (`_cachedPlayablePosition`): the full duration for a file
source or a finished rolling-cache download; else, for an Ogg (Opus, Vorbis) or
FLAC download, the exact time read from the partial file; else the running
download's fraction, or its received bytes at `resolvedBitRate` when the length
is unknown (MP3 and AAC keep these estimates), floored to whole seconds. The
exact time comes from `readCachedAudioExtent` (`cached_audio_extent.dart`): the
first 4 KB give the format (`OggS`, `fLaC`), the Opus pre-skip or Vorbis rate and
the FLAC STREAMINFO, and the last 128 KB give the granule of the last complete
Ogg page, or the first-sample index of the last FLAC frame whose header passes
its CRC-8 and continues the previous header's frame. The part file is
`'<cache>.part'` (Android LockCaching) or the sidecar's `activePartFilePath`
(desktop); both start at byte 0 and hold the full stream, also while an offset
transcode plays. `_probeCachedExtent` reads it at most once a second, from
`_refreshBufferState` events and from one trailing one-shot timer that re-probes
a second after each result (a held or slow Android download sends no player
events). The timer stops after five unchanged results, on a song change, on
cache completion and on dispose; the next event restarts it. The probe keeps the
largest value per song and file, and ignores a result for another song or part
file; an I/O error, an unknown format or a zero extent (only the
Opus header and tags pages so far) leaves the estimate in place without a
notice. The second range starts at `_playerRangeStartOf`: the
stream's `positionOffsetMs`, else the target of the last seek in this queue
occurrence (`_playerRangeStart`, dropped on another song, on a native loop
or advance, and when the seek fails or is cancelled). It is drawn apart only when that start is more than 2 s past the
cached range and the player's range reaches beyond it; otherwise one range is
drawn as before. The player re-opens its stream after a seek and so reports
only a short window while the cache keeps filling. Seek deadlines and recovery
still read the player's own buffered position and received bytes. Diagnostics
report `playerBufferedPositionMs` (raw), `cachedPlayablePositionMs`,
`cachedPlayableSource` (`full`, `exact`, `progress`, `bitrate`, `none`),
`cachedExtentProbes`, `drawnBufferedPositionMs` (the line) and
`drawnAheadStartMs`/`drawnAheadEndMs`. For queued songs,
`MediaItem.duration` remains authoritative while a transcoded decoder reports a
growing partial duration; the decoder duration is only a fallback when metadata
is unavailable. The inactive crossfade deck exists only while crossfade is
enabled and is created, synchronized, or disposed as that setting changes.
Its clones of lock-cached sources use direct streams so two decks never rename
the same partial cache file.

Both decks use `handleInterruptions: false`: Navis owns interruption/noisy
handling for the session. The vendored Android ExoPlayer always applies audio
attributes with `handleAudioFocus=false`; `audio_session` shares a single,
idempotent Android focus request, so starting the incoming deck does not request
competing focus or pause the outgoing deck. Genuine OS interruptions still
cancel the fade and pause both decks.

The cellular gate introduced by `331311eb` (mobile data optimization) now applies
to opening a remote incoming source, rather than disabling all crossfade. The
runtime setting keeps the user's crossfade intent and passes
`crossfadeAllowStreaming=false` on cellular. A fade resolves its target through
the existing source resolver with streaming forbidden: permanent download →
completed rolling cache → refusal. The inactive deck holds only that local
song during the overlap, so remote neighbours cannot be prefetched by the
second player. At handoff it inserts/appends the rest of the queue using
`_inactiveDeckSource` (followers of the outgoing deck's writers, else plain clones,
#672), preserving the incoming position and
occurrence. One shared load deadline bounds the entire handoff preparation,
including row lookup, source resolution and native queue edits. Failure restores
the outgoing deck, and token checks reject late preparation results. A remote
target keeps the ordinary single-deck transition and
reports `crossfade.disabledReason=cellular`. Gapless ignores the network type; preload policy is
unchanged; a setting-disabled fade reports `disabledReason=setting`.

Long-song overrun guard: the pre-fade delay is computed at trigger time, so
`_startCrossfade` subtracts the prewarm time from it. When the incoming deck is
ready the fade loop measures what is left of the outgoing song and shortens the
ramp to end 100 ms before it; under 500 ms, or when the incoming song (known duration) cannot hold the ramp plus the margin, it records `too_late`, cancels the
deck and lets the song advance gaplessly (marked like a failed fade, so it is
not retried for that occurrence; Repeat One retries after the wrap). If the
outgoing deck still gapless-advances into the incoming song mid-fade
(`_outgoingAdvancedMidFade`), `_resolveCurrentQueueMetadata` keeps returning the
outgoing song (so snapshot, media session and position stay on it), the index
listener skips the event, sets the outgoing deck to 0 and the incoming deck to
full volume before any await, and completes the hand-over at once. The shown
and saved position stay at the outgoing song's end meanwhile
(`_transportPosition`), so the display switches to the incoming deck's
position without a jump and the retired deck never plays a second copy.
`setVolume` during a fade scales by the stored ramp length (`_crossfadeRampMs`),
not the configured duration. Inside the hand-over window the position stream, `setVolume` (outgoing stays 0, incoming full) and the previous-track decision all use the held outgoing state. A hand-over that fails (incoming
deck not ready) cancels the fade and replays the withheld index event.

The play lifetime Future is observed for failures without awaiting playback
completion. The existing fade timer waits for incoming `playing` and `ready`
before reducing the outgoing volume, serializes and awaits volume writes, and
uses the shared ReplayGain/user-volume/ducking base for each song. Mute and
volume changes preserve ramp proportions. Each awaited fade write rechecks the
current volume base before advancing, so an intervening mute or duck cannot be
overwritten by the old base. If a swap is superseded while listener cancellation
awaits, the unchanged active deck regains its listeners unless the handler is
disposing. Play/ramp failures log, increment phase counters, retain a credential-free `lastFailure`, cancel the incoming
deck and restore the outgoing volume for sequential fallback. This establishes
player state, not audible output: physical-device listening remains necessary.

Crossfade starts after pending seeks settle. Normal crossfade with Repeat One
prepares that same materialised queue entry on
the inactive deck at position zero, overlaps the ending and fresh start, then
uses the existing deck handoff and listener rebinding. The queue occurrence,
metadata and repeat mode stay the same; position and media-session state switch
to the incoming deck and the new position is persisted. Each completed
self-handoff starts one new scrobble/play-history session, while prewarming or
cancellation does not; the outgoing session's submission threshold is checked
before the fade begins. Smart mode never self-crossfades under Repeat One,
even without album metadata. Songs shorter than twice the fade duration loop
natively, and changing to Smart or leaving Repeat One cancels a pending
self-crossfade. A native wrap that wins the race with preparation cancels that
fade and leaves the next ending eligible; preparation time is deducted from
the wait to the self-fade boundary. Repeat Off/All retain their existing
next-entry and wrap rules.

Queue edits do not wait for a fade, so the deck
is checked by content, not length: before a fade the deck is loaded unless it
holds exactly the materialised queue (song ids, canonical ids matching) and is
not idle (just_audio drops an errored deck to an idle shell that keeps its
sequence); an
edit that lands while it loads makes it load once more, and a second change
degrades that transition to gapless (`prewarm_failed`). Prewarming has the
load deadline; a timeout retires only the inactive deck so a late native load
cannot take over, while the active queue keeps playing sequentially. The
incoming deck must still hold the queue, at the next song, when the fade
starts, and still hold
the queue at the hand-over; otherwise the fade is cancelled and the active
player, which holds the queue, continues gaplessly (`deck_mismatch`). No fade
starts while a queue load is in progress, and a song whose transition could
not be prepared ends gaplessly instead of reloading the deck on every
position tick; once another entry plays (or any queue command runs), that
song's transition is tried again the next time it plays. In-place refreshes of a queued song
(artwork, liked state, canonical id) do not count as queue changes
(`_RevisionedList.replaceAt` leaves `structureRevision` unchanged), so they
neither abort a release nor invalidate the deck. `GET /v1/playback/status`
reports `queueSettled`, `playerVolume` (the active player's volume, where the
Dart ReplayGain cut shows), `playerMatchesQueue`, a `crossfade` block (active,
inactive deck length and match, outcome counts by phase, `disabledReason`,
`lastFailure`, and active `outgoing`/`incoming` deck maps with `playing`,
`volume`, `positionMs`), `queueLane` (the
running work's kind and age, and the waiting kinds) and `recovery` (the stage
of the latest seek or stall recovery). The native order is read from each
source's `MediaItem` tag, or for an Android lock-cached stream, which is built
before its `MediaItem` and carries no tag, from its stream URL's `id`
(`navisNativeSourceSongId`).

Windows and Linux playback wrappers share a private base that delegates the
playback, startup-observer and batch-editor contracts without wrapping streams.
Each public wrapper owns its platform bridge. Teardown begins delegate cleanup
immediately, disposes the bridge, then awaits handler disposal.

On Android and iOS, audio_service is initialized once per process with a
`SwitchAudioHandler`. Each session attaches a new real-time projection and
playback handler to that registration. Teardown switches the service to an idle
handler and closes the old projection's subscriptions and streams, so reconnecting
in the same process can bootstrap playback again.
Session teardown also clears the abandoned bootstrap future and attempt gate.
Saving an authenticated session restarts an existing bootstrap controller; a
normal playback request can also initialize a fresh handler without a forced
retry. The stopped bootstrap state remains failed until either request.

Handler teardown starts full cleanup synchronously through `beginTeardown`;
`disposeHandler` awaits the same cached future, including decks, artwork,
sidecar, subscriptions, browse notifications and owned stream controllers.

Startup waits for cache maintenance before restoring or synthesizing a queue,
so stale partial-file cleanup cannot race a new lock-cache download. If the OS
sends duplicate Play requests while the queue is empty, they share pending
preparation; the newest Play restarts it if superseded work left no playable
queue. Only the latest transport intent may admit fallback. Load ownership is
captured after saved restoration's own generation changes, so an unavailable
large queue can still fall back. Recent, liked and radio fallbacks honor the
Play intent through the existing queue-loading path and start playback. Before
admission they recheck the originating transport generation, play intent and load
ownership. Radio carries that guard through its recommendation fetch; a newer
Pause or Stop discards the unadmitted fallback. After provisional admission,
startup-selection ownership and queue-loading play intent guard later awaits.

Now Playing receives a handler-owned `TransportVisualCue` for every manual
Previous/Next outcome, regardless of whether it originated from touch, swipe,
keyboard, headset, or an external media session. Successful manual changes use
a 220 ms clean artwork handoff: the previous cover drops away, the new cover
settles without lateral travel, and metadata fades upward only after artwork
settles. Automatic advances use a short non-directional focus fade.
Previous restarts the first queue song even within three seconds when there
is no previous entry; Repeat All retains its wrap to the last entry. Both
in-app navigation and the previous-action rules restart at that edge.
Restart-current and unavailable-edge requests retain the same artwork and use
one small dynamic-color edge pulse rather than a floating icon; no UI animation
delays audio transport. Reduced motion applies direct state changes with
accessible feedback only. The clone-only presentation API can drive these
states without starting audio or modifying a queue.

### Sync Flow

Android library-sync and download notifications resolve localized strings through
callbacks only when a notification is about to be shown, after Android runtime and
progress-throttle checks. They use the current app language override, otherwise
the platform language, with English fallback. Constructing the notification
collaborators does not read locale settings or open the database for localization.

1. Callers submit a `LibrarySyncRequest` through the coordinator-facing
   `LibrarySyncEngine.requestSync` interface. This immutable request carries
   origin, intent, target, and an ephemeral network grant shared by
   planning, admission, and execution. Priority, coalescing identity, interaction
   policy, circuit probing, and diagnostics-history intent derive from those
   fields; the durable contract version is stamped at history insertion.
   The request distinguishes automatic catalog checks, manual catalog checks,
   Repair Library, target hydration, and auxiliary refreshes.
   `LibrarySyncPlanner` selects the smallest safe plan: probe, targeted
   hydration, delta reconciliation, catalog snapshot, compatibility audit, or
   full repair. The scheduler admits one immutable `SyncExecutionPlan` per
   run, including its endpoint allowlist and data/concurrency budget.
2. `AdaptiveLibrarySyncCoordinator` serializes runs. The `library_sync_work`
   table is the durable queue for deduplication, cooldowns, checkpoints, and
   resume; the run request/attempt/outcome tables are diagnostics history,
   retaining the chosen plan and redacted terminal result alongside the work
   queue. The coordinator restores interrupted attempts. Its
   `SyncPlanExecutor` receives the selected immutable plan directly through
   `executeSyncPlan`. `DriftLibrarySyncEngine` implements only that executor
   contract: catalog execution requires a plan, whose kind and request intent
   determine repair, discovery, audit, or hydration continuation. Freshness
   gating belongs to the coordinator, and catalog runs never absorb auxiliary
   refreshes. Recovery and execution share lease acquisition, write fencing,
   and release; execution alone adds the periodic heartbeat. Endpoint aliases
   live on `SyncEndpoint`. One `LibrarySyncPlanKind` selects planning and
   execution budgets; only the diagnostics-history boundary maps its durable
   work names to the older stored plan indices and diagnostics labels.
   Planning derives conditional-index support directly from the active server
   capabilities JSON, without a state-table provider-profile mirror. A backend
   fingerprint change discards the old Navis sync capabilities, durable work,
   and candidate state while preserving provider capability metadata. Replanning
   to another coalescing key completes the superseded request as `skipped`;
   terminal completion is idempotent for shared waiters. Execution requests
   retain their ephemeral network grant. Durable inserts stamp the contract
   version and leave the legacy grant, priority, target identifier, and resume
   lineage columns at neutral values; no persisted coalescing key restores
   network consent.
   The coordinator deduplicates durable work, measures
   requests/bytes, and owns cooldown/circuit policy. Targeted work
   keys are namespaced by entity kind, so equal server IDs in different
   domains remain independent. The coordinator removes that namespace before
   passing an entity ID to a hydrator or server endpoint. Sync work
   uses one pure `librarySyncWorkAllowed` gate at planning, work selection,
   admission, and live request boundaries. Automatic broad work defers while
   Navis is backgrounded or playing. Queued manual discovery retains its
   explicit intent when an automatic foreground pass resumes it, including
   during playback. Its durable checkpoint restores intent, never a network
   grant: metered admission needs permission from the current request. The
   constrained Android background executor may run while hidden when playback
   is idle. Before creating its Flutter engine, the native worker probes the
   same-process audio_service session and records `deferredPlayback` when its
   processing state is non-idle, including paused sessions. It returns success
   so the next periodic dispatch can try again. During a pass, the headless
   policy tracker polls `isPlaybackActive` on the background-sync channel every
   two seconds; coordinator and engine gates read that cached flag. Hard probes
   retain their existing playback exemption at these gates. An unavailable
   playback probe conservatively defers work. Sync Settings presents the
   `deferredPlayback` outcome as "deferred playback", and diagnostics retains
   that bounded category. An explicit user refresh may resume queued broad work
   in the foreground, including during playback. Explicit catalog and auxiliary
   work continues if the app is then hidden, including with current mobile-data
   grants. Automatic visibility/playback gates and the idle-only hidden Android
   worker limit still apply. Interactive entity hydration can
   run during foreground playback; hidden foreground execution defers it,
   retaining the former request-scope visibility limit. Engine checkpoints
   use the admitted request scope's live policy, so a paused queue's current
   song ID cannot veto an otherwise eligible automatic pass.
   `LibrarySyncController` also coalesces overlapping app-level requests onto
   one terminal result, so setup, startup, user, and reconnect callers cannot
   mistake an in-flight state for a failed sync. A pull to refresh on the
   Library tabs and the Liked "see all" pages starts its sync through
   `triggerLibrarySyncFromPull` (`library_sync_provider.dart`), which returns
   once the controller reports running or failed (at most 800 ms) so the pull
   spinner does not stay for the whole sync. Progress shows in the
   `LibrarySyncRing` (`library_sync_status.dart`): a 48 dp ring button in the
   Library page header (the short-window tab row and the Liked "see all" app
   bars too; the desktop shell shows the same state as a sidebar row), visible
   only while a sync runs or after a failure. Tapping it opens
   `showLibrarySyncDetails`: a bottom sheet on phones and a window-centred
   popover on wide windows, both on the mini-player fill, with one outer height
   for every state. It shows a header (ring or glyph, title, one short line),
   a note and the buttons; running, the line is the time left when a hydration
   rate exists, else the stage. The step list appears only at the song details
   stage of a full sync (`librarySyncShowsSteps`: other modes use that stage
   for one playlist or album); liked items and playlists run afterwards in the
   coordinator without progress, so their row only ever shows waiting. A failed
   sync offers Retry. A failed sync also shows the dismissible
   `LibrarySyncFailedCard` above the Library tabs and the Liked pages; the
   dismissal (`librarySyncDismissedFailureProvider`, keyed by run attempt and
   completion time) is shared by every card, and a later failure shows again.
   The desktop sidebar (240 and 72 px forms) shows `LibrarySyncSidebarRow` under
   the destinations while a sync runs or after a non-silent failure; a click opens
   the window-centred sync details popover. The tablet rail keeps the header
   `LibrarySyncRing`.
   A silent failure (`isSilentFailure`, database busy) shows neither ring nor
   card, and the sheet then offers only Sync settings, never "Last sync
   succeeded". Home and these
   Library pulls also start a policy-gated, forced app update check without
   waiting for it; Library shows a notice only when an update is available
   (see Update Checker). Artist detail
   uses `RefreshIndicator.noSpinner` because its own header shows the refresh.
   One startup task owns the pass
   through session resets; epoch checks reject stale completion, and engine
   readiness schedules a successor only after that task drains. Pending durable
   work resumes only through the configured automatic interval or an explicit action; there
   is no short continuation timer. A queued full repair is the exception: it
   remains resumable but dormant until an explicit Repair Library action, never
   a startup, reconnect, resume, periodic pass, or Check for updates. Resume
   re-arms the periodic timer for at most one due staleness check; it never
   also schedules a startup pass. A startup or periodic caller also treats a
   not-yet-constructed credential-backed engine as pending rather than
   failure, then restarts its startup pass once the engine is available. A
   sign-in over kept data (`ServerConfigNotifier.save` found the retained
   profile) calls `catchUpAfterSignIn` before the session is saved: the one
   startup pass it starts then runs one normal Check for updates instead of
   waiting for the saved deadline. The in-memory flag clears once a completed
   check finishes (also when the check is deferred; a manual or repair run
   already in flight counts), on sign-out, and when setup owns the first sync.
   Only the pass that ran the catch-up clears it, never a joined automatic
   result. Offline, a missing engine, a silent lock timeout or a busy-lock
   deferral keep it for the usual retry triggers. A held lease keeps it too and
   re-arms a retry at lease expiry. A due deadline is then rescheduled from the
   completed check; a future one is left unchanged. A restart never sets it.
   page, entity, request, byte, or duration limit after doing work, it returns
   `partial` and preserves its checkpoint for the next pass. The same limit on
   automatic work remains `deferred`; offline, metered, playback, and
   background policy gates always remain `deferred`.
   Pending album details downgrade a successful catalog run to `partial` and
   withhold its catalog timestamp only when they block freshness. Albums whose
   incomplete server-detail classification still matches their current metadata
   do not block; other failures and unclassified pending work still do.
3. Reliable providers use conditional `getIndexes(ifModifiedSince)` as a cheap
   automatic check. The response is a conditional artist index, not a change
   feed, so its cursor advances only after every candidate and blocking
   hydration completes. Server-incomplete album details do not withhold the
   cursor after full promotion, hydration-only continuation, or incremental
   verification. Hard probes restore persisted freshness and classify the
   current pending albums against the same durable evidence, so unchanged
   probes preserve the Sync Settings server-incomplete notice. The next manual
   check can therefore use the saved cursor instead of restarting a full artist audit. An explicit refresh is not
   freshness-gated: it runs bounded
   delta reconciliation and always scans the first five
   `getAlbumList2(type=newest)` pages (500 entries), even when the artist
   cursor is unchanged. Their server positions are the primary Recently Added
   order; entries outside the observed feed sort only by server `created`,
   never a device synchronization timestamp. A full repair pages the complete
   newest feed into the hidden candidate and rejects repeated pagination before
   atomically promoting its ranks. If that explicit request
   is made offline, its durable work remains delta reconciliation and resumes
   when an eligible connection returns; it must never be degraded to an
   indexes-only probe. A queued automatic probe also remains queued rather
   than replacing an explicit discovery request. On a metered connection,
   ordinary Check for updates inspects one bounded 50-album newest page,
   hydrates at most three changed albums and reads the playlist list (not liked
   songs); it never runs an artist sweep or
   bulk-song index (this also holds for the scan-triggered snapshot: it needs
   one-time broad consent). Remaining work
   waits for an unmetered connection, the user disabling the unmetered-only
   setting, or one-time mobile-data consent for broad discovery. Discrepant
   on-server albums use ordinary song hydration and identity/cache reconciliation, so a new album does not wait
   behind a large rotating artist audit.
   The long-lived engine reads this policy directly from the root provider
   container at operation time; provider-local reads can retain the policy from
   an earlier offline operation after reconnect, while watching it would
   unnecessarily replace an in-flight coordinator.
4. Bulk-capable providers enumerate independent album/song pages with
   `getAlbumList2` and empty-query `search3` (the OpenSubsonic all-library
   form). Full-snapshot pages are
   validated and checkpointed into generation-keyed candidate tables that no
   app provider watches. A restart skips collected pages while users continue
   reading the previous committed catalog. Song pagination advances by each
   response's actual count rather than treating a short page as completion,
   since compatible servers can silently cap the requested result size.
   When a completed bulk index omits a stable tail because of that cap, a later
   catalog snapshot can carry forward locally verified songs only when its plan
   permits the bulk-song endpoint and the candidate's core album metadata and
   expected song count exactly match. Explicit Repair Library always hydrates
   the remaining albums authoritatively instead of carrying their songs forward.
   New, changed, or incomplete albums remain on the authoritative `getAlbum`
   fallback. So does an album that a finished, complete index lists only in
   part, even when its header did not change, up to half of the album budget
   left and at most 2,000. Such an album that is unchanged and complete locally
   is reused after all when its request fails (timeout, not found, forbidden)
   or its answer is unusable; an authentication error still fails the run. A
   complete index ended on an empty page and left none of the pending albums
   out. One that failed, repeated a page, hit the page limit or visibly
   stops short asks no extra albums: unchanged ones are reused.
   Some servers keep an album's `songCount` at its old, higher number after a
   song leaves it, so a snapshot or repair does not treat every short answer
   as damage. The songs of a non-empty, otherwise valid `getAlbum` answer are
   always added, also when it lists more or fewer than its `songCount`. A
   short answer replaces the album's songs, which lets the removed ones be
   relinked, listed as unavailable or deleted like any other absent song, only
   when the previous promoted snapshot got the same set of song ids, or this
   run's complete `search3` index lists exactly that set. An index, complete
   or not, that lists a song the answer omits contradicts it: the answer is
   then not believed, whatever the previous snapshot got, and is no evidence
   for the next one. Until then the album stays incomplete and keeps its other
   songs; a partial answer never takes a song another album's answer staged. A
   song id that any `search3` page or `getAlbum` answer of the run listed,
   under any album or none, is not removed by the run's stale-song pass.
   A believed short answer is only held in memory while albums are asked. When
   all of them were, the run first marks the candidate like one collected
   mid-scan and then marks those albums complete, so a candidate with a
   believed answer is never resumed: after a deferral, a hold, a failure, a
   cancellation or the app being closed, the next run collects a fresh one.
   A run that resumes an interrupted candidate (one stopped while asking)
   believes no short answer; it adds the listed songs and keeps its answers as
   evidence. A check that is always interrupted therefore heals only with an
   uninterrupted snapshot or Repair Library. Delta runs add no evidence and
   remove nothing on a short answer; a full answer to a delta or to opening the
   album drops the album's evidence, so the next short answer counts as the
   first one. A library with fewer pending albums
   than the bulk search needs, and no stored bulk query, has no index, so the
   change applies at the second snapshot: after the next server scan or a
   Repair Library, not at a second Check for Updates. With a capped or
   incomplete index, snapshots reuse an unchanged album, so the change applies
   once Repair Library has asked it and a later snapshot or repair gets the
   same answer. Empty answers stay incomplete. The evidence for the next
   snapshot is `libraryShortAlbumAnswers` in the Navis capabilities namespace,
   an album id to song-id hash map (at most 2,000 albums, short answers first)
   that each promoted snapshot replaces; runs that do not promote leave it
   alone, apart from the dropped entries above. An `index:` entry records what
   a complete index listed for an album that then answered in full: while the
   index lists the same ids, a snapshot
   reuses the unchanged album instead of asking again, and the entry never
   confirms a short answer. Album hydration and opening an album still reject
   a short answer.
   An album whose count stays too high, or whose short answer the index keeps
   contradicting, costs one request in every snapshot; while its last answer is
   not believed it is incomplete, so a delta run asks it too. Playing its artist
   asks such an album once more as well, because it has fewer songs than its count.
   Accepted limits:
   - When the index lists none of the missing songs, a server that cuts an
     answer at the same place twice is believed (owned songs are then kept and
     listed, not deleted).
   - A server whose `search3` still lists songs that are gone does not heal.
   - A song that left an album and that the index never listed stays while the
     index lists that album the same way, until Repair Library.
   - A song that moved to an album whose `getAlbum` fails in the run that
     removes it from the old one is treated as gone until that album answers,
     as when the old count is right.
   - A moved song named only by a later index page is not seen when every
     pending album is complete before that page.
   - A song still held under an album that the server removed goes with that
     album, also when the run's index named it elsewhere without staging it.
     The large-deletion guard and the dialog count it with that album, a
     provisional song too. A song that is kept after all (a download, a like, or
     any song of a liked or rated album kept for review) is still counted, so
     the number can be a little high.
   - A resumed run does not know what the interrupted one listed without
     staging it.
   Hydration progress advances only after an album has been written and marked
   hydrated; albums merely observed in a bulk search page are not presented as
   complete. Library shows hydration progress only while a run is active.
   Between runs the remaining backlog (`pendingHydrationCount`) appears as a
   status line in Sync settings, worded as a server-data problem when
   `onlyIncompleteAlbumDetails` says every pending album returned incomplete
   details with evidence matching their current metadata. The server-scoped
   `capabilitiesJson` Navis namespace stores `libraryIncompleteAlbumEvidence`,
   an album-ID-to-fingerprint map encoded as JSON. Fingerprints use the same
   name, artist ID/name, song count, duration, and cover art fields as song
   hydration change detection. Only non-conflicting incomplete responses add
   entries. Unchanged, unattempted albums retain them across runs; a new detail
   attempt revokes its entry before requesting data. Hydration, 404, transient,
   conflict, fatal, or interrupted attempts leave it revoked unless a new
   non-conflicting incomplete response is observed. Metadata changes, hydrated
   rows, and catalog removals invalidate entries when the pending set is read.
   Capability writes merge into the latest server JSON through the engine's
   existing helper. Classification is separate from transport, 404,
   authentication, network, and budget failures. Identity or track-membership
   conflicts are marked as conflicting snapshots by album validation and still
   block verification.
   Such server-incomplete albums stay in `pendingHydrationCount`
   and are retried on later eligible runs, but do not block current freshness,
   sync timestamps, or the artist-index cursor. A Library notice would never
   clear, because runs are budgeted and
   such albums stay pending. Catalog discovery remains indeterminate because
   its page total is an estimate and does not share a stable denominator with
   song hydration.
   Incompatible providers fall back to
   bounded `getArtists → getArtist → getAlbum` work using the same candidate
   boundary. Only a refused first album page starts that fallback, and the
   page is asked once more before its result counts: a server that answers
   then had a hiccup. That, and a later page refused, fail the run without
   removing anything. Whatever the artist pages leave out is held for
   confirmation, however little it is, and a song waiting since a library
   reset goes on waiting when they do not list its album (#1628).
   If `getArtists` is unsupported, the collector falls back to the compatible
   `getIndexes` artist index before treating the catalog as unavailable.
   With both refused and no album listed, the run fails unless the local
   library is empty too, with no song waiting since a reset.
5. Unhydrated artist, album, and playlist interactions upgrade matching work to
   interactive priority instead of starting parallel hydrators. Artist detail
   fetches `getArtist` on its first open in each server session (an in-memory
   set of hydrated artist ids, cleared on sign-out or server change together
   with the opens still in flight; an open that started in an earlier session
   enqueues nothing and cannot hold back the new session's open; a succeeded
   result marks the artist, so an offline or deferred open retries next time and
   opens while the server is unreachable skip this check), and on every open
   where the artist is absent, has fewer stored albums than its advertised
   count, or has no advertised count. The session check exists because a
   server's artist list can count local albums only: Octo-Fiesta's `getArtists`
   reports the local count while `getArtist` adds the remote
   `ext-deezer-album-*` releases under the same artist id, which then land in
   the Albums grid with the Remote mark and hide Missing albums. Concurrent
   opens of one artist share one request, and the artist and album pages wait
   for its result while they have nothing to show (see *Remote artist and
   album pages*). Its explicit refresh always requests
   that exact artist rather than a broad catalog run. Artist hydration stores
   the complete release metadata tree, while album hydration remains lazy and
   normally performs one `getAlbum` request plus one song transaction. Releases
   retain their stable provider IDs even when titles match, so distinct editions
   are never hidden. Background detail work adapts from two workers up to eight
   on Wi-Fi, four on other unmetered networks, and one on cellular; active
   playback caps it at two. A foreground full-catalog repair starts its
   per-album fallback at eight workers and may ramp to 24 on idle Wi-Fi. During
   active playback, an explicit repair remains bounded at four to eight Wi-Fi
   workers rather than falling to the ordinary two-worker interactive cap, so a
   server search-result window cannot turn the repair tail into a serial crawl.
   Concurrency backs off by two workers after a batch with a 429/5xx, timeout,
   connection error, or transport retry.
   Multi-album detail batches yield during song-row conversion while keeping
   reconciliation and identity matching on the complete fetched batch.
6. The transport interceptor owns at most one immediate idempotent retry and
   honors `Retry-After`. Durable work owns later attempts with exponential
   cooldown. Three consecutive failures open the endpoint circuit; user and
   interaction requests may probe it early. The request contract retains resume
   and reconnect origins that also allow an early probe, but the foreground
   controller currently submits startup, reconnect, and scheduled checks with
   the timer origin. Resume only re-arms the periodic timer. These automatic
   passes respect the circuit cooldown. The cooldown is exposed
   as `LibrarySyncState.nextRetryAt`, populated from persisted state at launch
   and reloaded from it after every catalog run. Sync Settings renders it
   separately from `nextAutomaticCheckAt`, so a normal interval and a
   failure-backoff wait cannot be mistaken for one another.
7. Complete snapshots are generation-based. Old rows remain visible and
   reactive queries receive no candidate-page churn until all pages and
   required hydration validate. Promotion is one database transaction that
   upserts the candidate, remaps proven song identities, preserves active
   playback/cache/download dependencies, removes confirmed unseen rows, and
   advances the committed generation. Local likes and ratings made during
   collection are journaled and win over the older candidate snapshot across
   restarts and the atomic apply boundary. After promotion, unavailable albums
   continue as targeted hydration instead of rerunning the broad snapshot. Large
   deletion candidates (over 10% of an entity type or over 500 songs) require
   the same removal set twice, or a confirmed set that has since shrunk. The
   stale-song count is calculated only after candidate song
   collection/carry-forward; tracks belonging to an unresolved
   candidate album are retained until authoritative detail hydration succeeds.
   That fingerprint and its server-missing count are durable; Settings exposes
   the count and requires an explicit Apply library repair confirmation before
   it makes the second repair request.
   Promotion creates review entries for retained unavailable songs without
   replacing existing review decisions, including when the promotion is retried.
   Isolated detail 404s and an album omitted from one artist-detail response
   remain candidates until a complete snapshot confirms deletion; incremental
   artist reconciliation may only add or update catalog rows.
   Starred reconciliation follows the same offline-safety principle: a local
   star absent from one successful `getStarred2` response becomes a durable
   absence candidate, not an immediate unstar. Only its second independent
   successful absence clears the local star; a returned server star or pending
   local mutation clears that candidate.
   An album, artist or song the server moved to a new id is just as absent,
   possibly before any catalog pass has seen the move. So before the second
   absence clears such a like, something has to answer for it. An album or
   artist clears only when the old id still lists songs (an artist: albums;
   also none, when Navis stores no album for that artist and no awake
   `parent_moves` row says its songs just moved, as with track-only
   performers; not while the artist is marked `pendingRebuild`, as a library
   reset is then why Navis has no albums). Where the songs went never vouches
   for the old like.
   A song's like clears only when `getAlbum` of its stored album lists that
   song id without `starred`; listed with `starred`, not listed, album gone,
   empty, error or no budget keeps the like. A song with no stored album is
   asked with `getSong` and clears only when the answer has the same id and no
   `starred` (finding the id alone proves nothing: a server may still answer
   for a dead one). Liked songs of one album share one request, also with that
   album's own like. Not found, empty, an error or no budget keeps the like;
   after a full sync a deleted album or artist is listed in Unavailable Items
   and no longer asked about. External ids clear without asking. A run asks at
   most 20, taking parents and song groups in turn, starting with whichever
   has waited longest, so neither crowds out the other, and starts none after
   10 s or with under 5 s left of the run, within its request and album
   budgets; those kept go to the back of the queue, and a lost connection ends
   the checks. A confirmed clear drops its absence evidence, so a like that
   returns needs two new absences. A song's confirmed clear is also journaled
   like an unlike made in Navis (not for external ids), so a later relink of an
   older copy does not bring the like back; like any song unliked in Navis, the
   row is then retained silently (no Unavailable Items entry) rather than
   deleted if the server later removes it. A kept song stays an ordinary row
   under its old id until a full sync or album hydration relinks or retires
   it. A liked song retired by hydration is listed after the next full catalog
   comparison. Album
   hydration rejects an album answer whose `songCount` differs from
   the songs it lists; a full sync uses a shorter one once it is confirmed
   (see the snapshot rules above).
   Known limits:
   - A server whose album listing still says `starred` after an unlike keeps
     the like until it is removed in Navis.
   - For a song that gets a new id, one Navis and any other client are enough
     for an unlike to be undone. Navis remembers an unlike of the new id only
     once it has seen that id liked and then confirmed it unliked here. An
     unlike made before that, or a full sync or album open that relinks before
     the second absence, lets the relink like the new id again. The same holds for a
     second device that still holds the old id and never saw the new one
     liked.
   - On a server that moves the star to the new id, the old and the new entry
     are both in Liked Songs until the relink.
   - A backlog of gone likes delays a real unlike, at 20 checks per run.
   - While a large deletion waits for confirmation, kept songs also stay on
     their old rows.
   - A song the index still lists under an album the server removed counts in
     that large deletion, although the server still names it.
8. Search and discovery metadata stays provisional. Canonical hydration uses
   same ID, one unique recording MBID, or one unique compatible exact metadata
   match. Proven aliases are applied to playback before provisional cleanup, so
   cached remote songs auto-merge without interrupting the active source; late
   cache completion also resolves through the alias.
   The Navis Search presentation path merges cached and API results by ID and
   orders artists, albums, and songs by relevance tier, source preference, and
   stable input order. Source preference only breaks relevance ties: exact
   remote results stay above weaker on-server matches. An artist whose name an
   abbreviation query spells ("ratm") shares the prefix tier, behind Deezer
   popularity and ahead of plain prefix matches (diagnostics label it
   `initials`); for such a query Deezer's artist hit with no library row is added as
   a remote `ext-deezer-artist-<id>` when the result already has remote items. This ordering is not
   applied globally to `search3`, synchronization, discovery, or identity
   matching.
   External-catalog provenance is an independent persisted property:
   `isExternal: true` means the item is remote-only, while `false` means it is
   on-server even if Navis has not indexed it locally. Explicit API values win;
   only missing values use the `ext-*`, `remote-*`, and `pl-deezer-*` fallback.
   Broad snapshot candidates discard external rows. Targeted external detail
   trees remain provisional and are visible only through exact artist/album
   relationships; an individual album-detail response is content authority
   only and cannot override already persisted catalog membership or parent
   artist metadata that it omits or contradicts. Canonical promotion clears
   `is_external` only when a catalog-authoritative snapshot later observes the
   item on-server. Cache
   and download ownership do not affect source. Schema v73 repairs legacy
   `ext-*`, `remote-*`, and `pl-deezer-*` rows that were stored as local before
   provenance became reliable, so they no longer leak into Home or Albums.
   Remote status is rendered contextually: a neutral globe-and-Remote pill on
   browsing artwork, an inline label in dense rows and playback metadata, and
   a metadata chip on detail screens. Local/on-server media is intentionally
   unlabeled, and cache/download indicators remain separate availability
   states. Song lists use the shared `RemoteSourceMetadataLine`, which keeps
   the indicator on the subtitle line and lets long metadata truncate first.
   This contract covers Home, ListenBrainz weekly recommendations, liked
   songs, artist top tracks, Match Flow, queues, and downloads; those rows
   suppress artwork overlays and preserve the same height and alignment for
   local and remote entries. Each indicator owns one stable semantic node in
   the normal tree. The desktop hover explanation is a pointer-transparent,
   visual-only `OverlayEntry` with inherited themes and no semantic children;
   it uses the shared `NavisTooltip` to avoid Material `Tooltip`/`RawTooltip`
   and their `OverlayPortal` semantics reparenting on Flutter 3.47.1.
   Browsing song rows share `DesktopSongActions`: the enclosing adaptive row's
   wide mode shows local Like and Download beside More; compact and medium
   modes retain More. Mode depends on usable pane width and text scale. Generic
   callers without a row scope retain the 1100px window-width fallback.
   Remote-only songs receive no local-server controls. Whole-entity playback preserves a mixed
   supplied local/remote list without identity-canonicalizing it into local
   rows or applying ID-based Match Flow expansion, so a matched remote source
   remains in the requested queue. ListenBrainz weekly playlists follow this:
   Play and Shuffle queue every matched song in playlist order
   (`ListenBrainzDiscoverPlaylist.playableSongs`, on the server or remote)
   through `replaceWithSongs`, which saves remote rows as provisional first,
   while Download takes only songs on the server. A row tap in the weekly page
   or the desktop Home panel follows Album Queue
   (`listenBrainzPlaybackFrom`): on, it queues the playlist's matched songs
   from that row, as Artist Top Tracks does; off, only that song. Before
   1.4.1 Play and Shuffle skipped remote matches and taps always played one
   song (single-song taps came from commit `a8b639af`).
   Album Queue applies to every song list the same way: a tap queues the
   whole list from that row when it is on and plays only that song when it is
   off. The shared helpers in `play_song_in_collection.dart`
   (`playSongInCollection`, `playTableSongInCollection`,
   `playSongIdInCollection`) hold that rule for Trending and "This Is" rows
   (index among the resolved songs; unresolved rows do not play), Home Most
   Played, Recently Played and the desktop album list, album and playlist
   detail rows, Artist Top Tracks, weekly playlists and Downloads. Liked lists
   keep their own `shouldQueueLikedPlayback` rule (Album Queue and Liked
   Queue), and Play, Shuffle, search results and the song context menu's
   "Play now" keep their own behaviour. The liked queue on Home and in Library
   is exactly the liked songs, in `likedSongsProvider` order (narrowed by
   Downloaded only and the Library type filter); songs of liked albums are not
   added. Home loads that list with the section, not at the tap. Downloads
   "Play now" follows Album Queue, like its row taps.
9. With **Background Sync Only on Unmetered Networks** enabled and no broad
   mobile-data grant, fresh metered automation is a hard probe: one conditional
   `getIndexes` request with retries disabled. Turning that setting off permits
   ordinary automatic delta work on cellular or metered Wi-Fi. A current bounded
   mobile-data grant also permits queued automatic delta work; fresh automatic
   planning with only that bounded grant still selects a probe. Automatic
   playback and visibility limits remain in force. Interactive artist/album/playlist
   hydration remains allowed with 16 MiB/response and 32 MiB/interaction budgets.
   Enumeration, audits, starred sync, pending broad
   hydration, and Repair Library stay deferred unless the user grants an
   ephemeral one-time mobile-data override or disables the unmetered-only
   setting. Live network policy is re-checked at page and hydration boundaries;
   a transition to a restricted metered connection without a current grant
   checkpoints and returns `deferred`. Cancellation returns work to the queue.
10. Starred content and playlist headers are independent auxiliary targets.
    Catalog checks and repairs do not update them as incidental executor work;
    their user-facing states are **Updating liked items** and
    **Updating playlists**, not catalog-sync progress. A scheduled catalog
    check drains each due target (12 hours), preserving its separate playback,
    foreground, offline, metered-network, retry, and backoff policy. An
    explicit Check for updates or Repair Library always drains both companion
    targets with explicit intent, including while playback is active, but still
    respects offline and metered-network limits. Under the restriction in item 9,
    the bounded grant of a live user request also admits the playlist list (one
    `getPlaylists`), never liked songs: Check for updates, a pull on
    Home, a pull or Retry on the Playlists page and the user's own create, rename or delete, from anywhere (adding,
    removing or reordering songs only while the page is open). Only opening the
    page does not. The check after signing in to kept data is such a request
    too, so it may send one `getPlaylists`. Changed playlists are only queued;
    their songs load when opened or on an unrestricted connection (see item 11). The grant is
    never stored with the queued work: a playlist refresh that needed it and
    fails or is cancelled goes back to the queue without backoff, where
    automatic sync still finds it on an unrestricted connection. A finished interactive row passes
    neither its class nor its priority to later background work. An explicit
    request does not share a companion refresh already running: it runs its own
    afterwards. Durable per-target completion
    and backoff control freshness independently; a failed auxiliary target
    neither repeats a committed catalog nor suppresses the other target. The
    auxiliary freshness clock is the single
    `library_sync_state.lastAuxiliarySyncedAt` column: the coordinator
    advances it from completed starred/playlist-header work rows, independently
    of catalog execution. The retired per-server capabilities-JSON timestamp
    is no longer read or written. The catalog circuit breaker does not
    suppress these independent endpoints.
    Genres are not a sync target: they arrive as a field of the song rows the
    catalog sync already fetches (see "Genres").
    Starred reconciliation
    excludes queued local star/unstar actions until they reach the server.
    Favorites, ratings, artwork revisions, and identity reference updates
    announce update-only Drift writes, avoiding delete-cascade invalidation
    of dependent tables.
    Playlist headers upsert without replacing parent rows, so an unchanged
    header refresh cannot cascade-delete cached membership. Both header and
    detail hydration persist the optional Subsonic `readonly` field, and its
    changes count as header changes. Adding it to serialized evidence causes
    one refresh of non-empty server playlists after upgrade. Local playlists
    are excluded from header reconciliation and fetch scheduling. The
    authoritative header list prunes confirmed server deletions and queues new, count-changed,
    or metadata-changed playlist contents for resumable targeted hydration.
    A playlist is queued when its `getPlaylists` entry differs from the one it
    was last queued with. That evidence is kept in its work row, which is not
    pruned while the playlist exists, so a server that sends no `changed` date
    is not reloaded for age. The stored playlist row is not compared, since the
    `getPlaylist` answer overwrites it and some servers' two answers disagree.
    A song count that differs from the device's queues a reload only if the
    device also differs from what the last load left (`loadedCount`).
    Explicit favorites include referenced external/provisional identities while
    ordinary library enumeration remains canonical. Best-effort detail
    hydration of incomplete starred songs stops at the first non-successful
    album result and shares the outer run’s cancellation and transport state;
    cancellation still terminates the enclosing sync. Sync requests use
    per-request cancel tokens, held only while in flight, so completed responses
    are not retained. Targeted operations share
    one terminal-state runner that clears active hydration on every result.
    Album and playlist budget or incomplete-detail stops retain one pending
    hydration. Auxiliary policy and response-budget stops report deferred;
    malformed or incomplete auxiliary snapshots still fail.
    Membership in a starred snapshot counts as a favorite even when its optional
    timestamp is absent.
    Eligible automatic catalog checks inspect at most two newest-album pages
    each configured due interval, even with an unchanged artist cursor; manual
    checks inspect at most five. A recorded discovery-debt streak
    (`libraryDiscoveryDebtStreak`, persisted per server when a check hits its
    page cap without ever reaching known, unchanged content) keeps the probe
    on schedule and widens the admitted automatic delta-reconciliation budget
    to five pages until known content is reached, retaining the same request,
    byte, duration, and hydration limits; a streak past the escalation threshold
    (`discoveryDebtEscalationStreak`) hands deep discovery to a queued delta
    reconciliation. Automatic discovery defers during playback or
    hidden foreground execution; fresh metered automation without background
    permission or a broad grant remains a hard probe.
    Reliable providers also run a weekly rotating audit;
    incompatible providers use one bounded daily partition, never a periodic
    full scan.
11. Queued playlist contents are loaded by the sync itself (#1596). Each
    catalog request starts, behind its companion refresh and without awaiting
    it (a rebuild screen or Sync Library Now is done before them), one load at
    a time over the runnable `playlist:` work rows: never-failed rows first,
    each an ordinary targeted request with its own execution lease, budgets
    and backoff, so another sync can take the lease between two. A successful
    explicit playlist-list refresh (a pull, an edit or opening the Playlists
    page) starts them too, on a restricted metered link only with the consent.
    They are background work: playback, a hidden app, offline, a restricted
    metered link (unless the request held the one-time `broadMeteredOnce`
    grant), cancel, sign-out, an account change or a held lease stop the pass,
    and a stopped row stays `queued`, also after a kill. These automatic loads
    never preempt a live Android worker; the worker watch goes on with them
    when it ends. They also go on at app start, on a check that finds nothing
    due, when the app returns, and with a new engine after the sync interval
    changes, all without a catalog request and also with automatic sync off.
    Playback stopping does the same. An engine replaced while it still refreshes
    the list hands what it queued to the new one. None of these asks a server
    that is known to be offline. While a cache renewal is required or still being
    decided they wait too, so nothing loads into a library about to be erased. A
    cancelled open of a playlist is queued again by the next header refresh, and
    a library reset from the app cancels these loads and waits for them before it
    erases.
    Three loads in a row without an answer from the server end the pass, and
    the triggers above ask nothing until the first of their backoffs has run; a
    sync or a playlist pull still starts its own pass. The playlists that got
    no answer are queued again without their backoff, and the hold ends, when
    the reachability status returns to online or the app switches to the
    server's other address. A sync, check or pull in the same engine that
    succeeds does the same, but only while such a hold is set (and not an
    automatic one during playback, nor one the network rules keep from asking
    for content). With one address, a server that comes back while the status
    never left online is therefore noticed only that way; one or two unanswered
    playlists then wait for their own backoff. A cancel made while this release
    waits for a running pass stops it. A failing playlist otherwise only backs
    off itself. A playlist over its byte or time limit is held with the same
    growing backoff, on every network if the limit was hit on an unmetered
    link. A hold made on a metered link (`overBudgetUntil` in the checkpoint)
    binds only there. The user's own open or pull always asks. The Android
    worker does not load playlists: its run is short and the app does it. A
    library reset drops the server playlists' work rows with their songs, so
    the next header refresh queues each again, also without `songCount`. An
    answer without its entries or an explicit zero count empties nothing. A
    server that sends no `songCount` cannot empty a playlist at all: an answer
    without songs looks incomplete there, so the stored songs are kept. Server
    playlist edits go straight to the server and have no unsent state on the
    device; device playlists are not part of this.
12. Home ListenBrainz discovery polls the startup sync gate and uses the sync
    completion bridge for refreshes instead of subscribing the stream to sync
    progress. Its derived showcase watches the discovery stream once, avoiding
    a reactive dependency diamond during large repairs. From app settings the
    stream selects only the ListenBrainz user name and token-valid flag, so
    unrelated saves (Playback autosave, appearance, desktop volume persistence)
    do not restart it; a validated token refreshes it through
    `listenBrainzDiscoverRefreshEpochProvider`.
    Weekly matches are rechecked on two schedules. Every resolve, including
    the one the bridge starts after each library sync that succeeded or
    partly succeeded, runs the local pass for every recommendation without
    a song on the server, remote matches included; a remote match switches
    to the library copy once its album is on the server and synced, and
    stays remote otherwise. The server is searched (`search3`) for a new
    week, for the per-playlist Match action, and once a day for an unchanged
    week: then unmatched, unclear and remote tracks are searched, a copy on
    the server is preferred over an equally good remote one, and a remote
    match is only ever replaced by a server copy, never by another remote
    result or a failed search. Each playlist's `searchedAt`, stored as its
    weekly cache row's `fetchedAt`, records the last search and is kept by
    local-only saves. Before 1.4.1 remote matches counted as resolved, so they
    never switched, and unmatched tracks were searched again on every
    launch. The bridge skips its refresh when another refresh started after
    the sync finished (Home pull-to-refresh starts a full one), so the full
    refresh is not replaced by a cached re-match. Cached matches take their
    current library rows on load (`_attachListenBrainzLibraryRows`); a song
    the server has deleted reads as unmatched instead of staying playable.
    The stream also yields a resolve whose counts are unchanged when a track's
    matched song or server status changed.

The provider fast/compatibility split and explicit repair terminology follow
the public principles documented by
[Symfonium](https://docs.symfonium.app/wiki/providers/sync-media-provider-data/)
and its
[Subsonic compatibility modes](https://docs.symfonium.app/wiki/providers/subsonic-opensubsonic-media-provider-configuration/).
OpenSubsonic documents the conditional full-index semantics of
[`getIndexes`](https://opensubsonic.netlify.app/docs/endpoints/getindexes/) and
the [`getScanStatus`](https://opensubsonic.netlify.app/docs/endpoints/getscanstatus/)
contract.

#### Scan awareness, catalog availability, and identity recovery

- **Scan detection.** Navidrome exposes no change token below the scan, so a
  newly completed scan (`lastScan`) is the only signal that song tags
  (ReplayGain, titles, genres) or membership changed. `getScanStatus` is read
  through the typed `SubsonicApiClient.getScanStatus`; standard
  `scanning`/`count` fields are supported and `lastScan` supplies the scan
  token. A completed token that no promoted snapshot has covered opens a
  pending reconciliation (`library_scan_observation`). The coordinator turns it
  into one durable `catalogSnapshot` work row (priority 70, above a queued
  delta) before selecting resumed work, so the ordinary resume path runs the
  existing bulk `search3` snapshot, diff analyzer, deletion guard and
  promotion, and promotion marks reconciled only the scan the candidate was
  collected under. The coordinator makes
  one unscoped `getScanStatus` request (`SyncPlanExecutor.observeServerScan`,
  outside the run budget) only on a catalog pass that could run a snapshot: a
  manual Check for updates, or an automatic pass that is due, with a baseline,
  on a network and visibility state that admit a snapshot. A work row the
  trigger wrote (its checkpoint carries the scan token as `evidenceVersion`)
  never runs on a metered connection without the one-time broad mobile-data
  grant, at enqueue, at selection and at execution, so a snapshot an
  interruption left queued, or a Wi-Fi pass that flipped to cellular, stops
  there too; the first-setup snapshot is unchanged. A manual check runs the
  snapshot whenever the server has scanned since the last reconciled one. An
  automatic pass runs it at most once per 24 hours from the previous attempt
  (the work row's last transition; a clock that moved back counts as due), and
  a failed snapshot retries automatically at most once per 24 hours too, while
  a manual check retries it at once
  (except on a server without a scan time, below). A failed or incomplete rescan snapshot is
  not a successful check and leaves the failure circuit alone. While a
  large-deletion candidate waits for confirmation no new snapshot is queued, so
  the retag in that candidate waits with the deletions. Installing the update
  runs one snapshot at the first eligible pass if the server scanned since the
  last reconciled token. A server that answers `getScanStatus` without a
  `lastScan` records no token, and one without the endpoint is recorded once as
  unsupported; both keep the album verification rotation (16 albums per pass,
  7 days), and the one-request observation still runs before each eligible
  manual or due automatic pass. Neither can say that the server rescanned, so
  they get the same snapshot without a token: on every manual check, and, only
  while the status reads idle, on a due automatic pass at most once per 24
  hours. So every manual check there walks the whole catalog (without a usable
  bulk song index, one request per album), and a manual check pressed while an
  automatic snapshot runs starts a second walk after it. Two exceptions. After
  a failed snapshot, a manual check inside its retry backoff runs the
  incremental check instead, so a walk that keeps failing does not hide new
  albums; checks spaced wider than the backoff try the walk again and fail. A
  completed Repair Library that published its catalog counts towards the 24
  hour limit; one that a scan deferred does not, and a snapshot already queued
  before the Repair still runs once. A walk over one run budget continues on the following passes until it
  finishes; the daily limit applies from there. Without any scan status a
  running scan cannot be seen, so an automatic pass never queues it there,
  though it does finish one that a manual check started (large removals are
  still held, likes kept). The observation
  answers which case it is (`TokenlessScan`), from the current read, so a
  server that stops sending `lastScan` still gets the daily snapshot. Its work
  row carries the stored token, or `tokenless`, as `evidenceVersion`: the same
  metered rule applies, and a server that alternates between sending and
  omitting `lastScan` does not change it. Without a token two idle reads whose
  item `count` differs are a scan too. An interrupted scan snapshot without a
  token resumes like any other candidate (24 hours from `candidateStartedAt`);
  equal album pages can hide renamed song files, so a stale one may promote old
  song ids, which the next snapshot repairs. When a scan defers the promotion
  of a snapshot whose collection read idle without a token (a changed `count`,
  or a scan running at the end), its pages are stored under the `scanning`
  sentinel and collected again; Repair Library and first setup resume theirs,
  and so does a snapshot that picks up a deferred Repair's candidate. Collection reads the token before it starts
  and promotion re-observes it: if a scan landed mid-collection the promotion
  waits, the ledger records `scanChangedDuringCollection` (with a per-server
  deferral streak in `libraryScanDeferralStreak`), and the candidate, stored
  with its collection token (`libraryCandidateScanToken`), resumes only while
  the server is still at that token; otherwise its pages are discarded and
  collected again. A candidate whose collection read a running scan is stored
  with a sentinel token (`scanning`) that no later read matches, tokenless
  servers included, so it is always discarded. A scan running at either
  observation defers the promotion, as does a status that cannot be read (a
  transport failure, or any failure once a token was stored, or the endpoint
  vanishing after it once worked) or that is supported at only one of the two
  observations. While no token has ever been stored, an API error answer
  (Subsonic code 0, 40 or 50, HTTP 404 or 501) reads as an unsupported endpoint like a
  missing one, so such a server promotes on every run (HTTP 429 and other 5xx
  stay unreadable, token or not, since a busy server mid-scan answers them); an
  unsupported endpoint at both never blocks. The exception to both is the queued
  automatic snapshot without a token: one that read idle without a token at
  collection waits on any other end read, whatever the server sent before, and
  on a server that never named a scan any other read at collection stops it
  before a page is requested. (A server that once sent `lastScan` and whose
  status cannot be read at either end follows the unreadable rule below, so its
  third try promotes; large removals are held there too.) It waits
  (`scanStatusNotIdle`) in its own streak (`libraryScanNotIdleStreak`), which
  releases nothing and leaves the scan-churn streak alone; the longer of the two
  streaks sets the backoff, then once a day. A run that began with a token
  keeps the rules above. Unreadable deferrals record
  `scanStatusUnreadable` and count in their own streak
  (`libraryScanUnreadableStreak`), which leaves the scan-churn streak and the
  coordinator backoff alone. At the third one a final status read decides: a
  quiet server promotes, a scan defers as above, and a status that is still
  unreadable releases the promotion (`scanStatusUnreadableCapRelease`). A
  catalog with no committed rows has nothing to delete, so first setup never
  waits on a busy or unreadable status. A cancel or background-policy stop
  during the promotion status read, the settle wait or the diff analysis ends
  the run as cancelled before anything is applied. A candidate written by an
  older build carries no token and is discarded and collected again once. A held large-deletion candidate is
  exempt from the token rule, and a run that carries the dialog's confirmation
  is exempt from the 24 hour resume window too: it always collects fresh
  pages, and its generation and start time pin the confirmation fingerprint.
  Only the explicit, one-shot confirmation of the Apply Library Repair dialog
  applies a held deletion. It is a `HeldDeletionConfirmation(serverId,
  generation, count, fingerprint)` that `repairLibrary` puts on that one
  request (`confirmsHeldDeletion`); it is never stored on a work row and never
  inferred from the origin, because Force rescan shares the `settingsRepair`
  origin and `repairLibrary` intent. The engine applies it only on a full
  repair for the same server that resumes the held generation, when the
  confirmed generation, count and fingerprint equal the stored hold and the
  recollected removal set has that fingerprint or contains only items the hold
  listed, after a check that the candidate was not discarded since the run
  began. A matching removal set alone confirms nothing: an automatic pass, a scan-triggered snapshot, a
  queued or failed snapshot row and Force rescan collect, find the hold and
  hold again. The coordinator therefore skips `catalogSnapshot` rows while a
  hold waits and leaves them queued. If the recollected set has anything the
  dialog's hold did not (even at the same size and generation), or another
  server, count or generation was confirmed, the run holds again and the
  dialog asks again. Items found again or relinked since the hold only shrink
  the set, so one confirmation applies what is left. Its songs are those
  without a staged row that the index no longer lists, and every one under an
  album the server removed, listed or not, provisional ones included. Rows a
  library reset kept (`pendingRebuild`) or already hidden (`confirmedMissing`)
  are not in it. For that check the hold
  also stores its artist, album and song ids, with the fingerprint, in one
  `library_sync_work` row (kind `heldDeletion`, status `held`, keyed by
  generation; never run, counted as pending or pruned). A new hold replaces
  it; promotion, Discard, a run that drops the hold or starts another
  generation, a library cache reset, a backend change and sign-out delete it.
  Without a readable row of the confirmed fingerprint (a hold from an older
  build, or after a cache reset) only the identical set applies. The protection windows for local stars and ratings
  and the `songs_verified_at` stamp begin when the confirming run started, not
  at the hold. If a scan lands during the confirming run itself, the hold is
  kept and the run is reported as deferred, so the repair row is not
  completed. The hold is also visible from the start of a confirming run, so a
  press that fails or is cancelled before the large-deletion check keeps it.
  One that stops after the check, during promotion, leaves the candidate
  `ready` or `applying`: the card and Discard are gone, nothing is removed, and
  the next run that collects the catalog holds again and asks again. Nothing
  retries a deferred confirmation by itself: automatic runs refuse a full
  repair, so only the user's next Repair Library press confirms it (the dialog
  shows again and carries a new confirmation), and that press releases the row
  at once (its short backoff never delays it). Discard removes the held
  candidate together with that server's queued or failed repair row; it is
  refused while a run holds the
  execution lease (the screen says so), and a run that finds its candidate
  discarded stops without restoring it. If the removal no longer applies when
  a scan lands mid-run, no hold or prompt is restored. When the status read
  fails (or the server has no status), the current scan is unknown: the
  candidate is kept and only the scan its pages were collected under is
  reconciled. A scan still running is a known, different scan, so a stale
  candidate is discarded. The token is compared before the album-page boundary
  check, so a candidate that cannot resume costs no page requests. A
  scan-triggered snapshot whose promotion waits is reported as deferred
  (`scanChanged`, and `LibrarySyncState.scanDeferred`), not as a success: it
  shows neither an update notice nor a mobile-data action, the Android worker
  records it as `deferredScanChanged`, and neither `lastCheckedAt` nor
  `lastCatalogSyncedAt` advances. Its work row stays queued (a queued row
  ignores the 24 hour attempt clock, which the requeue still stamps) with the
  existing 15, 30 and 60 minute backoff, and a manual check retries it at once.
  Each deferral counts in a streak; a pass whose streak reaches three waits a
  bounded window for a running scan to finish and releases the promotion of the
  data it just collected once the server is quiet (`scanChurnCapRelease`
  ledger entry), which leaves the newer scan pending; a collection that began
  mid-scan is never released this way. If the server has still
  not settled, the retry after the third backoff step and every later one waits
  at least 24 hours, so a server that never stops scanning costs four automatic
  full passes in the first day (at 0, 15, 45 and 105 minutes) and one a day
  afterwards. A scan-triggered snapshot is not a repair: it bumps
  `cover_art_revision` only for songs whose cover id changed, never for a
  ReplayGain or play-count change, so artwork is not downloaded again.
- **Catalog availability.** Songs, albums, and artists carry a typed
  `catalog_availability` (`present`/`suspectedMissing`/`confirmedMissing`).
  Transport, authentication, rate-limit, and decoding failures never advance
  availability toward missing; only validated catalog evidence does. Items
  that disappear from a validated snapshot but still own user state —
  favorites, ratings, history, queue/playlist references, download ownership,
  or pending mutations — are retained as confirmed-missing instead of being
  deleted (previously only permanent downloads survived). Their
  `serverDeletedAt` marker keeps them out of normal Play All, shuffle, and
  download selection while review entries in `library_recovery_review` keep
  them recoverable; the legacy `removeServerSongsForPromotion` contract is now
  `retainOrRemoveServerSongs`. Album deletion and detail reconciliation use
  that same chunked retention path. Retained rows keep their cache files; only
  removed rows release file paths, which the caller deletes after its outer
  transaction commits. An isolated media-fetch 404/410 during a
  download records `suspectedMissing` on rows still reading as present —
  suspicion never hides content or advances toward confirmed absence.
  Promotion rewrites re-observed rows with cleared absence markers, and bulk
  selection excludes only validated-absent rows without a complete local
  copy, so offline favorites stay selectable (`_selectableForBulkUse` in
  `LibraryDao`).
- **Identity recovery.** `SongIdentityReconciler` matches on same ID, unique
  recording MBID, then exact normalized title/artist/album with the existing
  three-second duration tolerance, then (only when that tier found nothing)
  `singleCopy`: an external (remote catalog) single or EP named after its song
  (its album, minus a trailing "single" or "ep", equals the title) whose title
  and artist match exactly one library song, both durations at least 90 s and
  within three seconds, no MBID conflict. Albums such as "Fearless (Taylor's
  Version)", "The Remixes" or "MTV Unplugged" are never singles, so
  re-recordings, remix and live albums stay apart without a word list; the
  known limit is a same-title re-recording single against an unqualified
  library title. The tier is opt-in (`startSession(allowSingleCopy: true)`) and
  only `relinkExternalCopies` uses it, as a second session over the copies the
  exact tiers left alone. That relink runs for copies the user acted on: played
  or queued, downloaded, or liked (sync moves an unsent remote like through it).
  Bulk sync and promotion sessions never use the tier. Hydration batches see one
  album at a time and promotion sessions let the exact tier claim library songs
  before the single tier could compete for them, so neither can tell whether
  another library song fits; a single copy missed during sync relinks the next
  time it is played or queued. The relink runs the tier only when the search
  index covered every library song both before and after the candidates were
  read (`LibraryDao.isSongSearchIndexCurrent`, checked lazily), since a missing
  rival must not make the match look unique. A candidate several library songs contest stays
  unmatched and adds no review entry. A single's copy whose album copy is
  promoted in the same batch is left behind and relinks on a later pass. The
  identity key folds typographic quotes and dashes (`’ “ ” – ― ′ ″ … ʼ ´ −` and friends)
  like the ASCII ones. A `singleCopy` claim never contests a stronger claim on
  the same candidate. Two hard rules: contradictory
  non-empty MBIDs prohibit metadata-only matching, and ambiguity never merges
  regardless of page order. Matched claims buffer during canonical paging and
  apply at `finalize()` only after the complete replacement set is observed:
  a candidate contended for by several canonical rows is ambiguous for every
  claimant, and a same-identity claim keeps precedence over contested weaker
  claims (targeted hydration finalizes per album batch; promotion finalizes
  across the full candidate set). Candidate sets include retained confirmed-missing
  rows so a later scan can relink them. Rows a promotion itself preserves or
  retains (downloads of a rebuilt album) get a second pass in the same
  promotion, after the stale-song loop and before album/artist relinking, so
  they are relinked by the promoting sync rather than the next one. `remapSongIdentity` merges user state
  with local precedence (a carried like keeps its original timestamp; a carried
  like or rating is queued for the server through `star_sync_queue`; see
  "Album/artist relinking" for which write wins), drops the old id's
  absence evidence (the new id needs two absences of its own before a like
  clears) and transfers local mutation journals. If the canonical song already has a
  download-queue entry, remapping discards the old identity’s queue entries and
  keeps the canonical entry intact; otherwise it moves the old entries. A failed
  canonical entry is the exception: a queued, paused or running old entry
  replaces it, unless it is a failed quality change, which stays. A download
  worker reads its queue row again before it acts on it, so it files the
  finished download, or a rolling copy it promotes, under the id the row names
  then (a promotion without a row follows the alias) and asks a "not found"
  answer again under the new id. It discards its file when the row is gone, or
  when the song has a permanent download the job did not start with (a quality
  change replaces it instead). When both ids have unsent ListenBrainz
  feedback, the later one (`queuedAt`, then row id) is kept. The
  cache rows are read and the winner chosen inside the remap transaction: a
  complete permanent download always beats a rolling copy, whether or not its
  file is readable right now (an unmounted volume must not cost the download;
  the download-integrity path handles a file that is really gone), and
  readability only breaks ties within the same cache type. It
  writes the typed `entity_identity_aliases` table, shared across profiles.
  Schema 94 imports legacy song aliases as authoritative over typed song
  conflicts, keeps the newest remaining alias per entity type and old ID,
  clears song alias profile ownership, enforces that key, and removes the
  legacy song alias table; sign-out and data reset clear
  typed aliases. Cache and download ownership validation is storage-kind aware: Android SAF content URIs are
  validated through the platform bridge, never `File.exists()`. Identity
  remapping preserves every cache-row column, including storage kind; rolling
  cache pruning also recognizes content URIs even on legacy filesystem rows.
  A merge deletes one of two finished permanent downloads, so it waits while the
  old song may still be on the server: it names another album id than the new
  song, and in a full sync that album has not been read or the server still
  lists the old song. Album and playlist hydration cannot tell, so there it
  waits for any other album id, a missing one included, until the old song is
  marked removed. A full sync merges a song without an album id. An external
  copy always merges (#1887).
- **Album/artist relinking.** Candidate staging tables carry
  `release_mbid`/`artist_mbid` (schema 80) promoted from OpenSubsonic
  `musicBrainzId` fields; `EntityIdentityReconciler` runs inside the
  promotion transaction after rows are preserved and before stale-row
  deletion, and maps albums/artists only from a unique stable MBID on both
  sides or an unambiguous song-membership mapping with compatible metadata.
  Names compare case- and accent-folded (`foldSearchLetters`, the fold behind
  SQL `navis_fold`); an empty name never matches. A membership target with
  another name is only suggested, even when every song of the old album moved
  there, because a compilation can hold the same recordings (#1555). One
  album-only tier adds automatic matches (#709), logging one debug line per
  match:
  `foldedName` (last tier, before `missingFromCatalog`) matches an old album
  that has no provisional songs left (it survives only through album-level
  user data) to a candidate that was not a live album before this promotion
  (the engine passes `newAlbumIds`) when folded name and folded artist are
  equal and non-empty, and either both years are known and equal or a year is
  missing and the song counts are equal and known (0 counts as missing). A
  differing year or two different release MBIDs vetoes the match. Uniqueness is
  two-sided: exactly one candidate must qualify and no other old row may claim
  it, whether by `foldedName`, by an MBID/membership match or by a review
  decision naming it, and a retained-songs row that would qualify still claims
  it; otherwise the row is an `ambiguousMatch` review. Only candidates absent
  from `albums` before the promotion count as new: an album inserted between
  full syncs by the newest feed or incremental sync is deliberately not new,
  because a NULL `catalog_generation` does not prove it was never confirmed
  (unchanged albums are never re-stamped by a promotion). Artists get no folded-name tier.
  `recordings` (#1500) only suggests, for an album renamed and moved, where
  the album and every song got a new id. Before the promotion writes the new
  songs (one that keeps its id moves to its new album then), the engine reads
  the recording MBIDs (song `musicBrainzId`) of each stale album the user
  liked, rated or has an action queued on. It needs that list whole (as many
  songs as the stored song count), at least two songs, each with its own MBID.
  An album fits when its songs are all staged, both its staged and server song
  counts equal the old count and it holds every one of those MBIDs. An old
  album that would be `missingFromCatalog` gets up to five fitting albums, new
  or not, as Possible Replacements; the user's relink is what moves the like
  and rating. The older tiers are unchanged and can still match on their own.
  A server that sends no song MBIDs behaves as before. If the target's own
  songs cannot be read in the run that removes the old ones, no later run can
  suggest it.
  Song, album and artist MBIDs share whitespace trimming and case normalization.
  `remapAlbumIdentity`/`remapArtistIdentity` move song and album references,
  transfer star queue entries and local mutations, drop the old id's absence
  evidence, merge
  favorites and ratings with local precedence, and record typed aliases.
  A stored rating of 0 means unrated (Navidrome stores it for every unrated
  album): it reads as no rating on both sides of a remap, so it neither blocks
  a carried rating nor is queued as one.
  Star and rating are decided separately, the same way for songs, albums and
  artists (remote copies excepted). A write on the new ID wins while it is
  still queued (unless the old ID queued a later one; on a same-second tie
  the higher queue row ID is later), or when its `library_sync_local_mutations` row is newer than
  everything on the old side (old `starred` time, journal row, queued action);
  the old ID's queued action is then dropped and nothing is carried. Otherwise
  a queued action on the old ID applies to the new row, unlike and rating
  removal included. Otherwise a value already on the new row stays, and a
  carried like or rating is queued for the server.
  A carried value is not a user write: it is queued with the old side's own
  time (the like's `starred` date; the rating's journal time, else the Unix
  epoch), writes no journal row and gets a negative queue row ID, so it loses
  ties and never replaces a rating already on a later target. Queued actions
  that move are re-inserted with new row IDs and fresh retry state, so the
  acknowledgement of a send still in flight for the old ID cannot delete them.
  Journal rows are restamped at delivery, so a delivered write counts as of
  its delivery time. Two known limits follow: an older action delivered late
  can beat a newer one still queued on the other ID, and an old-ID change that
  was already delivered can lose to a stale value the new row got from an
  earlier snapshot.
  After an album remap, a library album that received remote copies (external
  provisional songs) is marked pending hydration so the targeted hydration
  drain and song identity pass remove copies the sync could not match (#707).
  A full-sync album upsert keeps such an album pending until the drain ran.
  Provisional songs with a like (`starred`) are never garbage collected.
  Stale albums and artists the user liked (#716), albums they rated above 0 and
  albums with a like or rating still queued, a removal included
  (their own state only, not a liked song, never an external row,
  `LibrarySyncDao.userChosenIds(ownStateOnly: true)`) are kept by
  `preserveCachedLegacyRowsAsProvisional` as bare provisional rows
  (`chosenAlbumIds`/`chosenArtistIds`, no songs retained), so the reconciler
  can move the like or rating to a re-tagged album or artist even without
  downloads. An unmatched one waits in review (the reconciler never reviews
  external rows); one kept only for a queued action is not listed. An album
  that returns under the same ID takes the server's value, also when that is
  0 or nothing.
  Rows held for review (a pending or kept-for-later review row, one shared
  predicate `_heldForReviewSql`) keep their like: star reconciliation does not
  treat them as absence candidates (`getStarredIds(excludeUnavailable)`; other
  provisional albums and artists, external or star-sync placeholders, follow
  the server's unlike as before), and the liked lists leave a songless held
  album or artist out. Provisional collection spares a songless provisional
  album or artist that is starred, so an external liked album is no longer
  collected while it is liked, and a library album rated above 0 while its
  review is pending or kept for later, or one while its like or rating is
  still queued. A library reset or minor app update (`clearLibraryData`) keeps
  songs with a pending or kept-for-later review, held (provisional) albums and
  artists with one, and the songs the user chose (like, rating, own or local
  playlist) whose album or artist has one, which also keeps that parent. A
  canonical album or artist with no such song is dropped and fetched again,
  unless it is liked or rated itself (below). It also keeps every hidden (server-deleted) song the user chose, with or without
  an entry, so the next full catalog comparison can list it.
  Review rows stay; the sign-out wipe (`ServerDataResetService`) still removes
  the library.
  It also drops any unfinished catalog comparison (`dropCandidates`): that was
  made against the rows the reset deletes, so a resumed one would store nothing
  it had classed as unchanged. A promotion that a reset overtook stops inside
  its own transaction, one that a reset overtook while it was starting or
  collecting stops too, and the required rebuild cancels and awaits a running
  check before it resets (#1503).
  Clean-up spares a kept-for-later song, and a rated song with a review of
  its own or its album's or artist's.
  A reset also keeps what was liked or rated and may be gone without Navis
  having noticed (#1501): library songs and albums with a like or a rating,
  and liked library artists. It marks the albums and artists that were live, or
  wait in Unavailable Items, `catalog_availability = 'pendingRebuild'`. For an
  artist the mark says why Navis has no albums, so an empty `getArtist` answer
  does not clear its like. For an album it is needed because every
  album that stood beside one looks new afterwards: a marked album is never
  matched by `foldedName` (it still claims its matches), so a like cannot move
  to a twin that was there all along (#1496), and clean-up spares a rated one.
  A quick check leaves the mark; the next full promotion clears it after
  reconciling, since every coexisting album is live again. So in that first
  check a liked album with a new id and no song evidence waits in Unavailable
  Items. Rows the reset kept (`pendingRebuild`) do not count in the
  large-deletion guard: promotion keeps what the user owns as unavailable, and
  a row that carries nothing of theirs is removed without asking.
  Evidence-less or contested rows keep their user state as provisional rows
  and become review entries with typed reasons.
  Incremental runs never see a complete candidate snapshot, so
  `relinkMovedParents` works from `parent_moves` instead, after every
  successful run. A promotion runs it too: its reconciler has no evidence for
  songs that kept their id, and on a server that says when it last scanned
  the first check after a scan is a promotion (#1477). It
  first drops evidence whose old row is no longer liked, rated or queued, then
  asks the server about each old id, whether or not song rows are left on it
  (incremental sync keeps the rows of files the server deleted). An old id
  that lists songs settles its rows (an artist that lists albums drops them);
  one that answers empty keeps them and changes nothing, as does a bare HTTP 404
  without a Subsonic error (a proxy whose server is away). After a not-found, the
  replacement must answer in the same run. A transaction
  then decides. For an album, a recorded song that sits on that replacement
  locally but is missing from its live answer means our rows are stale, so
  nothing is decided yet. Otherwise there must be one recorded target, no
  recorded song now elsewhere, a live target row and an equal folded name (for
  albums also more than half of the old size moved; rows left behind count as
  not moved). The old size is the larger of `max_song_count` and the number of
  rows on record. A renamed album is never carried from this evidence, as in
  the full sync's reconciler. Its old row is only closed when nothing needs
  carrying (#1477): besides the one target and more than half moved, the
  server's answer for the target lists every recorded song and is starred, the
  new row is liked here, the old album is not rated above 0 or the new row has
  the same rating, and no like, unlike or rating is queued for the old id.
  The remap then queues nothing. While only the local like is missing, nothing
  is decided; the next starred sync brings it. A renamed artist is reviewed:
  its star is not moved by the server. A later review of the same id that
  names no candidate keeps the stored `candidate_json`, so a snapshot does not
  erase a replacement an incremental run named. It then calls
  `remapAlbumIdentity`/`remapArtistIdentity`, which also moves leftover rows. A
  split or unproven move instead
  lists a liked or rated old row with a `missingFromCatalog` review and drops
  the evidence; a liked or rated one also turns provisional, so the review holds
  the like or rating from then on. A closed review of the same id is replaced by a new
  pending one; a review already open learns the replacement candidates if it
  names no live one. "Possible replacements" offers and applies only a live
  (not provisional) album or artist, and no removed song. A queued action alone is just dropped. Requests stay
  within the run's remaining budget (two per parent plus a free slot for a
  transport retry, order shuffled) and a lost connection ends the checks; what
  does not fit, or cannot be asked, waits. Starred sync asks for the old id
  itself before it clears a like, whatever the evidence says.
- **Hidden songs are listed (#1481).** Album hydration and album deletion keep
  such a song without writing a review row, and a promotion skips rows that are
  already unavailable. So every run starts with `dropRecoveredSongEntries` and
  ends (after all its albums and before the provisional garbage collection)
  with `listHiddenChosenSongs`, which drops again. A library reset drops them
  too: it is the last point that tells a live song from a held one (#1508).
  A hidden library song is never left provisional, so a search or the queue
  cannot revive it; rows an older build stored again that way are compared
  like rows waiting for a rebuild, outside the large-deletion count (#1534). A drop takes missing-song
  entries, closed and kept-for-later ones included, whose song is live again or
  gone, so that a later loss is listed again (a row a library reset kept, not
  yet reconfirmed, keeps its entry). A song that is revived and lost again with
  neither a run's start nor its end in between keeps its old entry. A listed
  song that is revived by opening its album and then hidden again by an
  incremental run is listed again by the next full comparison. Only when the
  run published a catalog comparison does the listing then add every
  unavailable song the
  user chose (`userChosenSongIds`) that has no review row, no complete
  permanent download and no id in any answer of that run, including ones an
  older build hid. An incremental check, or a full run that published nothing,
  lists nothing: the local library is no proof of what the server holds (a new
  copy may sit in an album not read yet), so the song stays hidden with its
  like and the next full comparison relinks or lists it. As in the promotion,
  an album that could not be read holds back no other song. Until listed, the
  provisional clean-up spares a hidden rated song. The closed or kept-for-later
  entry of a still unavailable song keeps its disposition. Known limit: a song
  chosen only through a server playlist, which the server removed from that
  playlist before the next full comparison, is no longer chosen and is not
  listed. The listing runs once per run, never per album, so a song that moves
  with the same id is not listed. Known limit: a starred sync, or a search,
  may have stored the song's new copy as provisional metadata, which the
  promotion's matching does not revisit for a song hidden earlier. The first
  full comparison may then list the old song. The next one relinks it and
  drops the entry only if that copy is the single match; otherwise the old
  song stays listed. No like is lost: it stays stored on the old song until a
  relink moves it to the copy. A matching pass widened to close this gap moved
  likes to other editions, so there is none. A library reset keeps a hidden
  chosen song
  that is not listed yet (the upgrade reset runs before the first catalog
  run); a hidden row is not made provisional. Album hydration or a canonical
  catalog or playlist write (`upsertSongs`) that lists a hidden song again
  clears both its tombstone and its `confirmedMissing` availability; a
  provisional write (`upsertProvisionalSongs`) clears the tombstone only.
- **Recovery review.** Pending entries (with evidence generation, reason, and
  saved metadata) surface in Sync Settings → Unavailable items
  (`/settings/unavailable-items`) for songs, albums, and artists with typed
  reason labels. Find match searches the current catalog for any entity type;
  every selection opens a preview dialog showing old and new metadata plus
  the exact references the remap carries over (downloads, playlists, history,
  queue, pending annotations, following songs) before applying through the
  same transaction as automatic recovery, and apply-time revalidation rejects
  a selection whose replacement no longer exists. Entries with recorded
  replacement candidates offer a possible-replacements action. The only entry
  point is Sync Settings, shown while the live pending count
  (`pendingUnavailableCountProvider`, a stream over
  `watchPendingRecoveryReviewCount`) is above zero; the Liked tab no longer
  carries a chip. The list shows Albums, then Artists, then songs grouped under
  their album (`songs.albumName`, read in one `getSongsByIds` batch; songs
  without an album name go under Other Songs). Keep All marks every still
  pending row `keptForLater` in one statement
  (`keepAllPendingRecoveryReview`). Remove from Liked (per song and Remove All
  from Liked for liked song, album and artist rows) always asks first and is
  never offered for remote (`ext-`, `remote-`, external) rows; album and artist
  rows (their old id is not in the catalog) and a song the server no longer
  has (`server_deleted_at`) clear the like locally only
  (`StarSyncDao.clearSongLikesLocally`, with `itemType` for parents: the
  local-mutation journal is read only by the next sync's snapshot guard and
  sends nothing) and drop the pending star deliveries of the row, while a held
  song with no deletion mark queues the unstar. A song that may still be on the
  server (live, waiting for its rebuild, or a hidden one that a search or the
  queue stored again, #1534) keeps its like and is offered no Remove from Liked;
  the rows are read again after the confirmation. Each album group's Remove All
  covers the same rows. Sync
  evidence never overwrites a user disposition.
  A song entry is always for a song the server no longer has, and its
  replacements are live library songs: an `ambiguousMatch` is recorded under
  each chosen old copy with the songs it could be (at most 25), never under the
  live song (#1502, #1527). It is recorded after stale retention, so a copy
  still `pendingRebuild`, of an album this check did not read, or listed by
  this run's search gets none; the screen also refuses to move a
  `pendingRebuild` song. Sync settings counts the entries the check recorded this
  way and left pending. Every run drops song entries whose song is live
  (older builds wrote such ones). The screen offers and applies only live
  songs (Find match excludes provisional rows before its limit), and never
  moves a live song away.
  Albums and artists are checked the same way: one that is live again, or waits
  for a rebuild, offers no Remove from Liked and is not moved to a replacement.
  Both actions re-check inside the transaction that changes the rows, so no
  sync slips in between (#1539).
  Only items the user chose are listed: starred, rated above 0, or in a local or own
  playlist (the same case-insensitive owner rule as `isOwnPlaylist`: a
  null owner counts, read-only and auto-imported playlists do not; the owner is
  the promoted server's user), never external (`ext-`, `remote-`) rows and never songs kept only by history,
  queue, scrobbles, downloads or match flows (they are still retained,
  silently). Song rows are recorded after the late identity pass so relinked
  songs are never listed, and every remap deletes its own pending row.
  Before it holds stale rows, a promotion drops the closed album and artist
  reviews (`expireClosedParentReviews`) of items in its snapshot and of stale
  ones still canonical, and a library reset drops those of items that are not
  held, so a later loss is listed again; the review of one that stays gone, and
  any "Keep for Later", stays.
  `autoResolveRecoveryReview` runs on every promotion and deletes pending rows
  (never a disposition, so an item that disappears again is listed again)
  whose id is live again (`missingFromCatalog` songs, and album and artist
  rows of any reason), that have an identity alias
  (an album or artist row only with nothing chosen left: a returned ID keeps
  its old alias), whose row is gone, or (song and missing-from-catalog rows) that no longer have a
  user-chosen reference. Star-absence reconciliation skips songs retained with
  `server_deleted_at`, and clears their earlier absence records, so a liked unavailable song keeps
  its like and needs two fresh absences after it returns. The pass is chunked
  (500 ids per statement), never per row.
- **Repair sessions.** Ordinary Repair Library runs non-blocking from Sync
  Settings. The settings action and authenticated diagnostics `/v1/sync/repair`
  route both enter through `LibrarySyncController.repairLibrary`. The coordinator
  owns an in-memory repair session whose mobile-data grant is applied at
  admission — before planning or durable work is joined — and survives retries
  and reconnects within the run. The grant is never persisted: completion, cancellation, sign-out, account change, and app
  restart all clear it. The blocking rebuild screen remains only for initial
  login, destructive cache reset, cache upgrade, and playback recovery, where
  no usable catalog exists.
- **Post-upgrade reconciliation.** Bumping `currentLibrarySyncModelVersion`
  arms the startup reconciliation for upgrading installations: the next
  launch schedules exactly one resumable full repair (deferred on cellular
  per policy), and the new version is stamped only when the repair finished
  with a promoted catalog, so a failed attempt retries on the next launch.
- **Artwork identity.** Cover-art cache keys compose cover ID, requested size,
  and a per-entity targeted refresh revision
  (`coverArtImageCacheKey(id, size, revision)`). Revision zero keeps the
  legacy key layout, so existing offline artwork survives the migration.
  Explicit repairs bump the revision only for entities whose server row
  changed — cards, queue surfaces, and the viewer pass the row's revision
  into `CoverArtImage`, so a bump refetches exactly those entries without
  global cache clearing — and the cover-art file service rejects
  HTTP-success payloads whose content type is not an image so error pages
  are never cached as artwork.
- **Artwork failure recovery.** Fetch failures carry a typed category
  (`CoverArtFailureCategory`): missing reference, auth rejection, network
  timeout, invalid payload, or decode failure. `CoverArtRecoveryCoordinator`
  evicts a corrupt or invalid cache entry exactly once per key for a single
  bounded refetch, and coalesces one entity-metadata refresh per missing
  cover reference (cooldown per cover identity per session) routed through
  the sync controller's deduplicated targeted requests under the coordinator
  lease so widgets retry the resulting cover identity. A server cover whose
  load times out is also retried by
  `CoverArtImage` itself, once per cache key after
  `kCoverArtTimeoutRetryDelay`, instead of keeping its placeholder until the
  page is reopened; a second timeout keeps the placeholder (external artwork
  is not retried). Changing the cover identity cancels a pending retry, as
  does removing the widget.

### Cache Flow

On Android, iOS and macOS the cache index is sqflite. `NavisCacheObjectProvider`
(`cover_art_cache_repository.dart`) replaces `flutter_cache_manager` 3.4.5's
`CacheObjectProvider`, keeping its database path. `CacheStore` calls `open()`
once and chains its lookups without an error handler, so neither `open()` nor
any query or write may throw. After opening, `PRAGMA quick_check` runs; a
damaged index (SQLite NOTADB or CORRUPT by primary result code, or a failed
check) is deleted with the image files under the cache's file directory and
reopened. A NOTADB file is deleted only when it is readable and lacks the
SQLite header, because iOS data protection can make a healthy file unreadable
before first unlock. Any other failure leaves the file untouched and serves the
session from an empty in-memory index, so lookups miss and refetch. The cover
manager's `emptyCache` (sign-out, clear cache, library reset) always removes the
image directory too on these platforms, because the index may be locked,
fallback or missing files an earlier fallback session wrote. Queries return empty results instead of throwing, and a
corrupt-coded query error moves the repository to the in-memory index until the
next open. A close waits for an open in flight, and repositories of one name
share a single physical close. Linux and Windows keep `JsonCacheInfoRepository`.

The shared cover-art manager strips URL user info and Subsonic authentication
parameters before passing URLs and default URL keys to `flutter_cache_manager`.
Its guarded HTTP service signs only the active server's exact cover endpoint
with current credentials, after queue admission and before dispatch. URLs for
other origins or paths never receive server authentication. AudioService uses the
same request-time signing through the current API accessor for HTTP session art
on iOS/macOS. HTTPS redirects to HTTP are refused. Riverpod owns both the shared
`navis_cover_art_cache_v2` and AudioService's `navis_system_artwork_cache_v2`
managers. Startup removes both old JSON/SQLite repositories (including temporary
and journal files) and their old image directories under temporary storage.
The v3 completion marker is written only after all cleanup succeeds, so profiles
which ran the earlier v2 metadata-only cleanup also receive the complete purge.
Ordinary artwork is refetched; permanent download artwork remains in its separate
durable store. Both keep-data and full sign-out, server-data reset, library-cache
reset, and Settings “clear covers” clear both managers. Cover storage accounting
sums both current directories without following links. Desktop diagnostics clones
use the same cache keys below their redirected `<root>/cache` temporary directory,
so the managers and storage accounting share the isolated artwork folders.
External artwork display and radio Now Playing prewarm share
`externalArtworkImageProvider`, wrapped by
`boundedDecode` with a 1024×1024 fit bound. Both edges are capped without
upscaling, and display reuses the prewarmed decode without an image fade. The
HTTP file service rejects a declared body larger than 20 MiB and aborts when
streamed bytes exceed that limit, including chunked, redirected and discarded
bodies. It uses the existing forced transport reset to stop an oversized body,
records an error outcome, and releases the coordinator slot.

Cover loads reuse `CoverArtLoadCoordinator`: four active slots, with one
reserved for critical artwork and three shared slots. Background work occupies
at most two shared slots, leaving room for an on-screen cover. `CoverArtImage`
registers visible interest only for actual viewport overlap (or visibility
notification); cards in its one-screen preload window register background
interest. Interest uses the HTTP request key (`coverArtImageCacheKey(id, size)`),
without the disk-cache revision, so targeted revision covers receive the same
priority and cancellation. A queued request created with live interest is
cancelled when its last interest leaves, including background preloads;
uninterested warmups retain their existing lifetime. In-flight requests finish.
Track-change Now Playing visual prewarm is background; the displayed Now
Playing cover retains critical priority.

Server-provided file extensions use a shared ASCII alphanumeric allowlist (1–10
characters, otherwise `bin`). Rolling audio and SAF staging filenames hash song
identities; generated native paths must stay inside their root. Permanent
download naming throws when all 100 collision candidates are occupied.

1. Playback starts → on Android/iOS `LockCachingAudioSource` writes the
   consumed stream into the rolling cache without a second download. Desktop
   (media_kit) cannot seek that proxy, so it streams over HTTPS while a
   sidecar download fills the rolling cache: each uncached track is fetched
   twice (a FLAC is typically 25–50 MB, and transcoding runs twice on the
   server). This is a deliberate cost of seekable desktop playback.
   If a known-length original sidecar with no HTTP compression loses its
   connection, it keeps the same contiguous part file and requests the rest with
   `Range` and, when available, a strong ETag or Last-Modified `If-Range`.
   Only an exact `206 Content-Range` continuation with the original total and
   compatible encoding is appended. When `If-Range` uses a strong ETag or
   Last-Modified, the continuation must repeat that exact validator; a missing
   or changed validator, `200`, `416` and mismatches discard the part.
   `Accept-Ranges: none` disables resume. Reconnect TLS/handshake failures use
   the same retry budget. Retries wait 1, 2 and 4 seconds, with the budget renewed
   after 256 KiB of new data. Backoff and reconnect obey the bridge pause gate
   and cancellation, and do not count toward the active transfer rate. Progress
   stays cumulative, publication requires the full length, and termination is
   reported only at the final end. Repeated native current-index events keep
   the active download through retries; only after abandonment can they start
   a fresh full GET. Unknown-length bodies and transcodes do not resume.
   Exhaustion leaves an active bridge playing without offering a
   lossless upgrade from an incomplete file. Without an origin validator,
   matching URI, range and length cannot prove that the representation did not
   change on the server.
2. After flushing and publishing the complete file →
   `RollingCacheManager.registerTrack()`. The mobile lock-cache source emits
   100% only after closing its write sink and renaming `.part` into place.
   A small file that
   holds a Subsonic error document is deleted instead of registered: Navidrome
   answers a stream it cannot serve with HTTP 200 and that document, and
   playback prefers the rolling cache over streaming, so keeping it would fail
   the song until eviction. Startup pruning removes such entries left by older
   builds, and the desktop sidecar refuses HTML, JSON and XML responses before
   writing anything.
3. Rolling registration checks and writes under one database transaction,
   so a concurrent permanent download cannot be downgraded to rolling.
   Cache manager reads the current budget and enforces it via LRU eviction
4. User pins content → Download to permanent cache (see **Download quality,
   concurrency and artwork** below)
5. Permanent download completion and rolling→permanent promotion pre-cache
   cover art using `kCoverArtStandardSize` and keep a durable copy in the
   permanent artwork store
6. A custom permanent-download root is user-owned: Navis records known files
   in its root `.navis-downloads.sqlite` sidecar and can adopt existing files
   only after an explicit preview/confirmation. The sidecar maps relative file
   paths to a profile fingerprint and song ID. The default download folder has
   the same sidecar: Sign Out and Clear Local Data drops its rows for files
   that are gone and deletes it with the last row
   (`forgetMissingIndexedDownloads`); a custom folder's sidecar is left alone.
   Paths inside a download folder
   are compared by key (`DownloadRootIdentity`): the path relative to the
   folder with `/` separators, reached through either the configured or the
   link-resolved spelling of the folder, and case-insensitive on Windows only.
   Sidecar keys written with `\` by older builds still match and are rewritten
   on the next write, and moves never treat the same file under another
   spelling as a separate destination. Supported media tags are a
   best-effort additional identity source. Unknown, ambiguous, and
   profile-mismatched files remain untouched. A transfer is written to
   `<final name>.navis-part` and renamed into place (with retries while
   Windows antivirus holds the new file) only after it completes, then
   tagged and registered, so an interrupted download never appears under a
   song's name. The name is looked at again right before the rename: a
   file that came there during the transfer stays, and the download takes the
   `[hash]` name. Only the song's own recorded file (same place and size) is
   replaced, and Navis's private staging file for an Android folder. Keeping a
   cached song as a download and moving downloads between folders look the same
   way, and take a further name; a move that is taken back leaves a download
   where it is when another file has its old name. The app shell starts `DownloadService` at launch (it was
   otherwise created only when a download control was first used), and its
   startup after interrupted downloads requeues them and removes
   only persisted, owned `*.navis-part` files from a custom folder without
   following links; folder scans ignore them. Promoting a rolling-cache file reuses an
   existing destination only when its size matches. Resetting server data (a full
   sign-out or server switch) removes the library rows but deletes only
   Navis-owned audio files; files inside the custom folder and Android SAF
   documents stay where they are.
   Leaving a custom folder follows the same rule. Turning it off (after a
   confirmation when a folder is configured) or choosing a different folder
   moves only downloads stored in Navis's own directory. Every file in the
   folder being left, filesystem or SAF, stays where it is under its own name,
   whether Navis downloaded or
   adopted it; Navis records no difference between the two. Navis forgets
   reachable `cached_tracks` rows before the setting changes, so startup
   normalization never moves them out later. Unavailable roots and missing or
   inaccessible files keep their records and bytes. With custom storage off,
   startup repair and normalization operate only inside the app-owned `audio`
   directory; retained user-folder references neither get deleted nor hold the
   app-storage queue, even after a restart. The folder's sidecar remains,
   so choosing that folder again re-adopts the files through the usual scan.
   That scan runs before the switch, so the import checks registration again
   when it commits: a file whose song lost its download in the switch is
   adopted rather than skipped as already registered. Choosing the active
   folder again moves nothing. Files count as inside the new folder through
   any spelling of its path or theirs, links resolved.
   Android uses a persisted Storage Access Framework tree URI rather than a
   filesystem path. A folder that a version before 1.2.8 stored as a plain
   path is turned off at startup under the same leaving rule: Navis forgets
   reachable downloads inside it before the setting changes and leaves the
   files where they are, and choosing the folder again as an Android folder
   runs the usual scan. The cached-track storage kind distinguishes Android SAF
   document locators from ordinary filesystem entries; SAF reads, writes,
   relocation, deletion, and offline playback go through the Android
   ContentResolver bridge and never overwrite unmanaged documents. Before a
   tree is activated Navis proves it can create, write, and remove a temporary
   Navis-owned probe document; a provider that fails that check remains
   unselected.
   The native bridge attempts to persist read/write grants before that probe.
   A `SecurityException` from a non-persistable grant is logged and leaves
   usability to the writable probe, including for app-owned diagnostics trees.
   Folder reconciliation first imports only unique manifest, embedded-identity,
   or indexed filename matches. Ambiguous and unknown files enter a transient
   manual-review screen; its local-song picker shows cover art and ranks exact
   title matches with liked songs (including liked-album tracks) first. Closing
   that review leaves unresolved user files untouched. Adopted files are never
   modified or moved: startup normalization leaves every file already inside a
   custom root where it is, the sidecar is their identity record, and adoption writes sidecar
   records in one transaction and cache rows in chunks of 250 (one
   `cached_tracks` notification per chunk). Only files Navis downloads itself
   carry identity tags; they are written to the local file, off the UI
   isolate and only when missing, before its single upload to a SAF folder.
   Legacy matching looks each distinct file title up in `song_search_text`
   (an indexed prefix read in the `normalizeSearchText` form, so titles in
   any script match) instead of normalizing the whole library. The caller
   refreshes first, and title lookup accepts only the current key version and
   unchanged raw metadata, excluding stale entries. FLAC
   identity reads are bounded to metadata rather than loading complete audio
   files; Android SAF reads identity metadata directly through
   `ContentResolver` without staging audio files. The Android storage channel
   runs on a background task queue (the platform thread is also Flutter's UI
   thread), lists a tree with one provider query per folder, and resolves the
   sidecar by path instead of listing the tree.
   Downloads metadata inspection uses `downloadMetadataGapsProvider`
   (`FutureProvider.autoDispose<DownloadMetadataGaps>`). Its single
   `CacheDao.getPermanentDownloadMetadata` query joins permanent cached tracks
   to songs and left-joins lyrics; rolling entries and orphan download IDs do
   not appear. Any non-empty synced or plain lyrics count as present, including
   rows carrying upgrade-failure metadata. Instrumental cache rows are also
   excluded from missing lyrics. The provider checks disk presence
   once per unique cover ID and groups missing artwork by album identity/cover
   ID (album/artist metadata when there is no album ID). Empty cover IDs are
   missing too. It exposes `songsMissingLyrics`, `albumsMissingArtwork`,
   `totalSongs` and `totalAlbums`, without requiring a server connection or a
   separate metadata table. `downloadBackfillProgressProvider` exposes the
   service's seeded progress stream. The settings UI owns invalidating the
   gaps provider after a run completes.
   The Downloads settings page shows these in a **Missing artwork and
   lyrics** section (`DownloadMissingSection`) above Clear: "N songs without
   lyrics" and "N albums without artwork" rows each push a plain list page
   (title plus artist; touch and desktop alike), and "Nothing missing"
   replaces them when both lists are empty. Loading shows a quiet "Loading…"
   row; errors show "Couldn't check missing artwork and lyrics" without a
   notice. **Backfill now** calls `DownloadService.runBackfillNow` and is
   disabled while a pass runs or the API client is absent (including sign-out);
   it shows the phase, done of total and a
   `LinearProgressIndicator`, plus the blocked reason (offline, waiting for
   Wi-Fi, lyrics service cooling down) and the last run's counts. The blocked
   reason is sticky from the last attempt, so it informs without disabling
   a retry when the API client is available. A running-to-idle progress
   transition invalidates `downloadMetadataGapsProvider`.
   The Downloads settings page retains the latest in-process scan's unresolved
   paths behind a disabled-or-enabled **Manual Matching** entry beneath Rescan.
   Its count badge and description expose how many files still need an explicit
   mapping; completing mappings reduces that count, while a new rescan replaces
   the transient queue. Choosing, disabling and rescanning the folder run in
   the app-lifetime `CustomDownloadFolderController`, one at a time, not in the
   settings page: that page is a tab disposed as soon as another tab is
   shown, and leaving it during a long scan used to stop setup before the
   folder was saved or before Manual Matching was filled in (issue #45). The
   page shows the controller's `busy` state. A clone diagnostics build reads a
   filesystem folder outside its run root as unset
   (`cloneDownloadFolderOutsideRoot`), and `DownloadService` refuses to scan
   or configure such a folder with a `FileSystemException` before any work,
   so a clone can no longer adopt the user's files and then show the folder
   as off.
7. Identity aliases transfer valid rolling/permanent ownership to a proven
   canonical server song ID; ambiguous permanent downloads remain local-only
8. Eviction removes orphan MIME sidecars and garbage-collects unreferenced
   provisional metadata while preserving active partial files and recent
   unowned audio files
9. Playback prefers completed permanent downloads unconditionally → eligible
   rolling cache → stream. Only rolling entries are filtered by the active
   streaming profile; Cached First, cellular cache preference, and offline
   playback permit any completed rolling profile.
10. Every app major/minor version change renews committed library and recoverable
   rolling-cache metadata through the mandatory full-screen rebuild. Patch
   releases keep the same epoch; legacy cache markers also require renewal.
   Fresh profiles without a committed catalog adopt the current epoch without
   a reset, and first setup stamps it when catalog readiness is recorded.
   **Repair Library** is the
   non-destructive server-catalog reconciliation: its candidate remains hidden
   until atomic promotion, and it preserves downloads, rolling cache, artwork,
   and the visible catalog until then. **Reset Caches & Rebuild Library** is
   the distinct device-storage recovery action: it deletes rolling cache,
   cover-art cache, and local library metadata, preserves permanent downloads,
   then starts a fresh catalog build. Settings keeps these actions in the
   separate **Sync** and **Storage & Cache** pages in the Library & Storage group;
   their metered confirmations, history origins, and full-screen progress
   states stay distinct even though both can collect a catalog. Choosing reset enters the
   shared full-screen required-library-rebuild route, which is also used for a
   first login, cache upgrade, Settings cache reset, and playback recovery; ordinary
   Repair Library runs in the background from Sync Settings. It blocks ordinary
   navigation until the catalog is committed, keeps users in place with retry,
   metered-data, and sign-out recovery options on failure, and only then opens
   Home. `LibraryCacheResetService` deliberately preserves permanent downloads
   and their files; the upgrade marker is written only after that full scan.
   The reset keeps song rows referenced by `play_queue_items`, device-only
   `playlist_songs` entries (`playlists.is_local = 1`), `play_history`,
   `scrobble_queue`, or `listenbrainz_feedback_queue`, their albums, and artists
   referenced by those songs or albums. These five referencing tables cascade on
   song deletion; retaining the songs preserves listening history and pending
   submissions,
   including retry metadata. Songs of a Match Flow are kept, so a flow follows song ids the server
   issued anew. Song rows named by `download_queue` are kept too
   (no cascade): a waiting download is dropped when its row is missing, and one
   the server no longer has is hidden by the rebuild like any deleted song.
   It also keeps every hidden song the user chose
   (see Hidden songs are listed). Retained songs and parents become provisional,
   hidden songs excepted.
   On-server songs awaiting reconfirmation also receive `pendingRebuild`
   catalog availability, excluding them from normal search even with queue or
   download references. This is distinct from isolated-404 suspicion, which
   remains searchable. Saved queue occurrences and playback state stay in the
   database throughout the rebuild, including failed scans and process restarts;
   live queue clears, edits, and shuffle persistence use their existing paths.
   No snapshot or post-scan restoration is needed. Authoritative
   sync force-applies re-observed provisional song and parent metadata by ID,
   including ratings and explicit null values, and clears availability/provisional
   markers. Provisional albums cannot carry old songs forward as authoritative
   hydration. Unresolved candidate albums defer absence confirmation until
   hydrated. Missing queued songs follow normal reconciliation: they are retained
   as confirmed-missing with `serverDeletedAt` regardless of parent IDs, and
   excluded from normal library selection. Existing playback source resolution
   prunes an unavailable retained song and its saved queue occurrences when no
   permanent download remains. With no queue, download-queue, Match Flow, device-playlist, history,
   scrobble, or feedback references, the reset clears the whole library. The delete remains
   one set-based SQL statement.

   Reset cascade audit (Drift table definitions): the five tables above are the
   only tables with `ON DELETE CASCADE` to songs; none cascade from albums or
   artists. `songs.album_id`, `songs.artist_id`, and `albums.artist_id` use
   `SET NULL`; retaining the parent chain preserves history's album/artist joins
   until rescan. Server playlist contents are recoverable and re-fetched;
   device playlist contents and saved queue state stay intact. Stars on
   song/album/artist rows and ratings on song/album rows are server-derived
   metadata refreshed on rescan; unacknowledged star/rating edits in
   `star_sync_queue` and mutation fences in `library_sync_local_mutations` have
   no catalog foreign keys and survive.
   `cached_tracks` and `download_queue` deliberately have no catalog foreign
   keys: permanent downloads and queued download work survive, while the reset
   explicitly removes rolling cache records/files. `external_lyrics_cache`,
   `album_info_cache`, and `match_flow_songs.song_id` also have no catalog foreign
   keys and cannot cascade on catalog reset (Match Flow entries cascade only
   when their own `match_flows` parent is deleted). Lyrics retain their existing
   cache/garbage-collection policy; this reset adds no cleanup.

### iOS Siri "Play X in Navis" (#530)

Siri plays from the Navis library through an in-app `INPlayMediaIntent`
handler, with no Intents extension. `AppDelegate.application(_:handlerFor:)`
returns `SiriBridge.shared` (`ios/Runner/SiriPlayMedia.swift`); the pure
`SiriPlayMedia` enum maps the `INMediaSearch` to channel arguments and Dart's
answers to Siri's response and resolution codes
(`ios/RunnerTests/SiriPlayMediaTests.swift`). `Info.plist` declares
`INIntentsSupported` (`INPlayMediaIntent`), `INSupportedMediaCategories`
(music) and `NSSiriUsageDescription`; `Runner.entitlements` carries
`com.apple.developer.siri` on the Runner Debug, Profile and Release
configurations.

The channel `com.navis.app/siri` is served by `IosSiriBridge`
(`ios_siri_bridge.dart`, created from the root `ProviderContainer` in
`main.dart`, because a background launch builds no widgets). Native to Dart:
`status` (`ready`, `signedOut`, `unavailable`; no search) and `playMedia`
(`mediaType`, `mediaName`, `artistName`, `albumName`, `genreName`; replies
`playing`, `slow`, `notFound`, `offline`, `signedOut`, `notReady`). Dart to native:
`ready` (handler installed) and `setVocabulary` (`artists`, `playlists`).
`siriPlayMediaRequest` turns the arguments into the query and extras of
Android Auto's voice search, so `NavisPlaybackHandler.playFromVoiceSearch`
is the one search both platforms share; an empty request starts instant
radio. Every native call answers its completion handler exactly once on the
main queue: `status` times out after 3 s (then Siri resolves normally), and
`playMedia` after 10 s (`.failure`). Dart gives a normal `playMedia` one 9 s
deadline from receipt over prepare and the search; if the search is still
running it replies `slow` (the load continues) and native answers `.success`,
so Siri never says "failed" while music starts. A replayed cold-launch intent
carries `deferred: "1"`: nobody waits on Siri, so Dart allows 30 s to prepare
and sets no overall deadline.

A background launch for an intent connects no scene, so no Flutter engine runs
and there is no Dart. That cold case answers `.continueInApp`; Siri opens
Navis in the foreground and the intent arrives as a user activity
(`SceneDelegate.scene(_:willConnectTo:options:)` and `scene(_:continue:)`),
which waits in `pendingSearch` until Dart sends `ready`.
`SceneDelegate.sceneDidDisconnect` drops the channel and `dartReady`, so an
activity arriving before the next engine's `ready` is held, not sent to a
dead engine. Only a warm app
(engine alive, a scene connected, Dart ready) answers in the background. The
`Navis Siri:` NSLog lines record the scene count, `dartReady` and the chosen
path per intent.

`INVocabulary` gets the top 500 artists by library weight and every playlist
name, pushed when the session is ready, when playlists change or a library sync
completes, and cleared on sign-out (empty lists clear and never prompt). SiriKit
has no album vocabulary type, so albums rely on Siri's own speech recognition
and the local fuzzy search. The Siri authorization prompt appears the first
time a non-empty vocabulary is pushed while the app is active; a push while the
app is inactive is kept (latest wins) and requested on the next
`didBecomeActive`.

### iOS downloads in the Files app

On iOS the permanent download root is `<Documents>/Downloads`
(`PermanentDownloadPathResolver.resolveDefaultRoot`), and `Info.plist` sets
`UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace`, so the folder
shows in Files under On My iPhone > Navis. There is no custom folder on iOS (no
security-scoped bookmarks): the resolver and `DownloadService` ignore a
persisted custom-folder setting, and Settings shows a note instead of the
switch. Because Files exposes all of `Documents`, nothing else lives there: the
database moved to application support (migration above). Navis does not delete
files it has no record of, so a file the user puts into the folder stays. A file deleted in Files is noticed at the
next launch, not live: `RollingCacheManager` prunes the stale record (the
song stops showing as downloaded; observed on the simulator), and
`DownloadService` startup recovery, which checks every record on iOS, re-queues
it when it sees the record first, as for a missing file on any platform. Downloads and the permanent artwork
store (`<support>/artwork/permanent`) are marked excluded from iCloud and iTunes
backup (`excludeFromBackup` on the `com.navis.app/storage_capacity` channel,
`BackupExclusion`): when the directory is created and once per process
otherwise, because deleting and recreating a directory drops the attribute. The
rolling cache and cover caches live in the temporary directory and are never
backed up.

iOS can give the app a new container path (a new UUID) when it is updated or
reinstalled, and Navis stores absolute paths. `NavisDatabase.beforeOpen` calls
`CacheDao.rebaseContainerPaths`, which rewrites the container prefix
(`.../Containers/Data/Application/<uuid>`) of every `cached_tracks.file_path`
and of the `path`, `partPath` and `publicationLocator` fields of
`download_queue.finish_journal` to the current container (the parent of
Documents) in one transaction. Drift completes `beforeOpen` before any other
query, so the audio handler's cache pruning and the download service's startup
recovery only see paths in the current container. It is a no-op off iOS, when
the home is not an app container (diagnostics clones) and when nothing differs. The container segment is matched non-greedily (the first one is the app's), and rows already under the current home are skipped in SQL. If the rebase fails, `NavisDatabase.containerRebaseFailed` is set and, for that launch, the rolling/permanent cache prunes, the rolling cache orphan sweep and the download service's missing-file reconcile and finish-journal recovery are skipped (each guard opens the database first, because the rebase runs on the first query), so no record or file is dropped over a stale path. The on-access repairs obey the same flag: the playback source resolver and the download queue's compatible-cache check still treat a missing-looking file as unusable (playback streams where allowed) but no longer delete the cache record or the local-only song.
No other table or index stores an absolute container path: the artwork index and
the download folder index are rebuilt from directory listings and relative
paths, and the cover-art caches store paths relative to their base directory.

Files shows the download folder read-write (`UIFileSharingEnabled` cannot
expose it read-only), so the user can delete, rename or add files. Downloads are
best removed inside Navis. A file deleted in Files is not downloaded again
automatically: the record is dropped at the next launch. Downloads made by
earlier iOS test builds under `<support>/audio/permanent` are left where they
are and keep playing in place (those builds were never released).

### Download quality, concurrency and artwork

Downloads, cover and lyrics backfill, lyrics, and song, album and artist details
are asked only from the server that owns the item (`sourceForProvider` returns
its client, which is given the full id like keys, rows and file names); a cover's
owner is read from the cover id. With a server connected that does not own a queued song, the row
waits without a failure, retry, timer or notice, and does not hold the completion
notice, a refusal hold or the no-space hold. A backfill pass leaves such songs
and covers out of its gap check, work list and totals, unmarked; the client
change when their server connects finds them.

**Quality preference.** Every download action calls `requestDownloadQuality`
(`download_quality_sheet.dart`); single-song menus share
`downloadSongWithQualityPrompt` (picker, enqueue, queued notice). It reads the saved preference from the
targeted-only `app_settings` columns `download_quality_mode` (`ask`,
`original`, `transcode`), `download_max_bit_rate` and `download_format`. A
saved mode returns its choice without UI and the queued notice names the
quality (`downloadQueuedNotice`); `ask` shows the picker: Original plus
96–320 kbps in the saved transcode format (MP3, AAC or Opus). While
`download_quality_prompted` is false, the first pick is followed by a
one-time "Always download in …?" dialog. Either answer sets the flag; accepting
saves the mode. Schema 90 adds the columns with the flag false, so every
existing install, with or without downloads, is asked once. Choosing a quality
in Downloads settings also sets the flag. "Change quality" on a downloaded
track always opens the picker; the stored quality queues nothing, and any
other keeps the old file until the new one is registered
(`changeDownloadQuality`, a queue row with priority 1), so offline, a failure
or a cancel loses nothing. The old file of a song in the player's queue stays
until the song, under its old or joined id, leaves it (`retainForPlayback`). In an Android folder a
same-format replacement takes the `[hash-2]` name. Auto-downloads of liked items use the saved
quality on Wi-Fi (original when the mode is `ask`) and the cellular streaming
profile on mobile data, and only for songs that are not downloaded yet: they
pass `skipDownloaded`, so no download is replaced for its quality. Full
settings drafts never write these columns.

**Original detection.** An original download records the song's bitrate, so
`isOriginalQualityDownload` treats a stored download as original when it has
no bitrate, or the song's own format (`sameAudioFormat`: `m4a`/`mp4`/`aac`
are one family) at no less than the song's bitrate. Enqueueing at Original
therefore skips songs already downloaded in original quality.

**Transcoded transfers.** `stream.view` requests never carry
`estimateContentLength`: Navidrome's estimate announces more bytes than it
sends, and the HTTP client then fails the transfer with "Connection closed
while receiving data" before the service's own length check. A transcode has
no Content-Length, so its progress is measured against `expectedDownloadBytes`
(duration x bitrate), clamped to 100%. A failure without an HTTP status stores
the redacted, truncated underlying error as its detail. After a 2xx response the
`content-type` names the stored format (`downloadedFormatFor`): a server
without the requested encoder that sends the original file stores it under
its real extension and bitrate. HTML, JSON and XML responses fail immediately
as `notAudio` and are never registered. Originals with a response Content-Length
must have exactly that many bytes before publication. A transcode's
length is never compared, so only non-empty content and the same audio
content-type gate are required.
Empty or short original files fail as `truncated`; part files are deleted and
the whole song restarts from zero on retry. Interrupted transfers are never
resumed.

**Concurrency.** `DownloadService` runs a worker pool. `effectiveConcurrency`
is 0 while paused or held by Wi-Fi-only, 1 on cellular, otherwise
`max_concurrent_downloads` (1–4, default 2; `kMaxConcurrentDownloads` bounds
server encoders, device I/O and streaming bandwidth). The pump runs on queue,
network and setting changes and when a worker ends. Only the network transfer
runs in parallel: the finishing step (rename, identity tags, SAF upload,
`cached_tracks` upsert, folder sidecar record, queue row removal) runs one at
a time, and destination paths of transfers in flight are reserved, so two
songs with the same artist and title take the resolver's collision suffix.
Each transfer has its own `CancelToken`. Cancelling an item
(`cancelQueueItem`, `clearQueue`) stops its transfer, deletes the part file
and removes the row. Pausing (`setPaused`, persisted in `downloads_paused`)
cancels transfers in flight and returns their rows to the queue. The saved
Pause and number of downloads are read before anything starts, by `start` or by
the pump if something kicks it first; a choice made meanwhile wins, and
unreadable settings count as not paused. A failed item waits out its backoff
(5 s × 2^retry, capped at three retries, in memory; a restart retries at once)
before the pump starts it again, and `markForRetry` notifies queue watchers.
`processQueuedDownloads` completes once no worker is running. The Android
progress notification aggregates every transfer in flight.

**Failure reasons and connectivity.** Schema 103 adds nullable `failure_reason`
(a `DownloadFailureReason` name), `failure_detail` (short sanitized status/byte
counts), and `finish_journal` to `download_queue`. `from102To103` uses guarded
column additions; shipped schema 102 is unchanged. The Downloads failed rows,
DownloadNotifier failure body and download diagnostics expose the reason.
A write-time storage/access failure also posts one held-download notification
with its reason when the hold starts.
Manual Retry and Retry all reset reasons and attempts; starting a retry clears
its prior reason, and success removes the queue row. HTTP 404/410 (`notFound`)
and error documents (`notAudio`) fail immediately without backoff; HTTP 5xx,
network/timeout errors and truncation use the existing bounded backoff. The
existing `networkTypeProvider` listener pumps the same service when connectivity
returns. Offline queues have zero workers, and failures observed after a
connection loss return to queued without increasing attempts. Filesystem
permission loss holds the queue for an explicit repair action.

**Server refusals.** HTTP 401/403 belongs to the song: the row fails at once as
`serverError` (detail `HTTP 403`) with no automatic retry. Three refusals with no
finished transfer between them hold the queue (`serverRefused`), because a proxy
may block an address that keeps asking. From the first refusal on, one download
runs at a time. The hold cancels nothing: transfers already running finish or
fail their own song. No folder check lifts it, only **Try Again**, Resume, Retry,
a new folder, the next return to the app (not a mere window focus on desktop:
each look fails one more song) or a drained queue. Try Again, Resume, Retry and a
new folder start the count over, so it holds again at the third refusal and a
new hold is announced. Up to three songs are asked by then, or four when four
downloads were running at once. A return keeps the count: one more refusal
holds again, unannounced. With nothing queued and nothing running (failed rows do
not count), the count and the hold are cleared. A real folder or space problem
replaces the hold. The count
lives in the service instance, which sign-out rebuilds.

**Capacity and storage holds.** Each worker checks destination free bytes
against the song size for originals or duration × bitrate / 8 for transcodes,
plus 10% and a 16 MiB margin. Capacity reservations share the existing serialized
finish gate so concurrent workers cannot spend the same free bytes. Album and
playlist enqueue estimates only newly queued songs; insufficient room issues
one notice through the existing folder-notice stream. Native capacity queries
use StatFs on Android, filesystem attributes on Apple targets (with a bundled
DiskSpace/E174.1 privacy reason), statvfs on Linux and GetDiskFreeSpaceExW on
Windows. Unavailable capacity reports are skipped; write-time storage errors
still hold work. SAF provider write/probe exhaustion is held separately from
private staging exhaustion. Automatic rechecks never clear a provider hold
from staging free space: provider capacity is unknown, so an explicit storage
repair/resume is required to try again. A repeated provider failure holds again.
SAF providers cannot report free space through the current
bridge: only the app-private staging filesystem is checked, and provider
ENOSPC/EDQUOT is handled on write. `noSpace` extends DownloadFolderProblem and
the same Downloads banner, cancellation and five-second storage recheck.
Preflight holds allow already admitted transfers to finish; write-time
exhaustion cancels active transfers. The hold
returns items to queued with `noSpace`, without burning retries or failing each
remaining song. Freeing space or choosing storage resumes the existing queue.

Original-response length validation compares `Content-Length` only for
unencoded/identity bodies: native Dio decompresses gzip, so encoded wire
length does not describe stored audio. Empty decoded payloads still fail,
and native transport/decompression errors still retry without registration.

**Recoverable finish and cleanup.** After integrity validation, the queue row
journals the destination, verified size/digest, format/bitrate and optional SAF
tree/relative path before rename/upload. Identity tags may change bytes, so the
intent is updated before SAF upload or registration. After publication it
records the published phase and exact locator returned by the provider.
Once the final file exists, cache upsert and queue removal commit together in
the existing DAO transaction.
Startup replays journaled final files only when size and digest agree; missing
or invalid files are requeued, and part files always restart from zero. Missing
permanent-cache files are requeued when library metadata still permits a
server download. Filesystem absence requires an explicit missing-path errno;
`stat`/`exists` can hide access failures and do not authorize record removal.
Permission and I/O failures retain permanent records, including local-only
songs, and finish intents until storage returns. Removing the download of a song
the server lost deletes its row (`deleteLocalOnlySong`) only when nothing of the
user hangs on it: a like, rating, play history, pending submission, saved-queue
row, device or own server-playlist entry, or an open Unavailable Items entry
keeps it, and the next published check lists a chosen one there. Startup repair completes
before workers start. Deferred recovery belongs to the service lifecycle:
teardown invalidates its generation and awaits it before server data can be
cleared. Reconciliation checks the generation after
storage waits and inside registration transactions to reject stale writes.
Unknown custom-folder audio has no finish intent and is left to the explicit
adoption/rescan flow.
Before a transfer creates its part file, the existing queue journal records
its exact path. Custom-root cleanup requires that persisted ownership and does
not follow links. Unowned suffix files are preserved and logged. SAF trees are
never swept for suffix files; only app-private SAF staging parts are removed.
Finish journals name a part only while verifying the actual part file; updates
after rename never infer another part pathname. SAF uploads retain the existing
document MIME type and provider capability contract. The bridge checks the
copied byte count and removes its own document on a write error; startup verifies
a journaled upload's digest. Mismatching destinations are preserved and logged:
an intended pathname or a previous publication does not prove ownership of
replacement contents. Conflict journals retain the path until the queue
starts a new transfer.
Native write errors retain errno
classification. No provider rename capability is required.
No startup pass deletes a download file for lack of a record, since that could
remove a user's own music. Some files therefore stay on disk: the file replaced
by an ordinary repeated download (only an explicit quality change removes it),
a leftover after a crash, the old file held for a queued song when the app
restarts before the song leaves the queue, a file whose delete failed, what a
cut-short wipe or folder move left, and the old copy after a database repair.
Navis's own `.navis-part` files in the app folder are still removed, and the
repair marker (`<db>.readopt`) also holds off the clean-up of removed songs'
files (`LibraryDao`). Playback priority remains permanent download → rolling
cache → stream.

**Files that may be the person's own.** A download on iOS (Files shows the app
folder), and elsewhere one outside app storage or inside the chosen folder, is
deleted or replaced only after a confirmation that names its path.
`DownloadService.ownDownloads` lists them for one action, looking at the chosen
folder once, and any doubt, a folder that hangs included, counts as own.
Every removal asks through `confirmAndRemoveDownloads`, which adds the warning
and reports what stayed; Change Quality asks its own question when the quality
differs. `removeDownloadedTracks` and `changeDownloadQuality` leave a file that
was not confirmed, and `removeDownloadedTracks` keeps the record of a file that
is still there after the delete. Sign-out, the recovery wipe and a server switch with local
data cleared do not ask per file: they delete every listed download in app
storage (on iOS every listed download), and their warnings say what can stay
(`withKeptFilesNote`).

**Custom-folder configuration holds.** `PermanentDownloadPathResolver` requires
an existing custom filesystem root and probes it with a disposable Navis-owned
write; it never recreates a missing mount. Unset, missing and inaccessible
roots report `DownloadFolderUnavailableException` / `DownloadFolderProblem`.
`DownloadService` checks the destination before queue workers and rolling-cache
promotion; Android trees use the existing `AndroidSafStorage.validateWritableTree`
bridge to check persisted access and safe replacement. Permission loss during a
transfer is also a configuration hold, including filesystem errors wrapped by
Dio. Workers return to `queued` without increasing retry counts or scheduling
backoff; other transient transfer failures retain the existing backoff.
A no-space hold clears when no queued items remain, even while offline or
paused; unset, missing and inaccessible folder problems persist with an empty
queue. The service exposes hold changes through `downloadFolderProblemProvider`,
and Downloads shows a `StatusCard` with **Try Again**,
**Choose folder** and **Use app storage** actions across tabs (a server refusal
offers only **Try Again**). **Try Again** is
the explicit repair (`refreshDownloadFolder`); Retry on a failed download runs
it too; with no folder set there is nothing to try and the button is absent.
The other two reuse the same picker,
confirmation and app-lifetime `CustomDownloadFolderController` as Settings. When
the card and the tabs do not fit, the whole page scrolls, with a scrollbar that
stays visible while the hold shows.
**Use app storage** skips confirmation when the configured path is unset or
blank. Disabling custom storage does not require the previous root to be
writable or even present: relocation uses it only as a pruning boundary,
preserves unreachable records, commits app storage, and resumes the held queue.
Cancelling the picker preserves the previous setting; a chosen folder is saved
only after validation and relocation, with path/kind/enablement committed in a
transaction. Folder setting changes and explicit queue processing recheck access
and resume work when usable. A held root is also probed every five seconds so
reconnected storage or restored access resumes automatically, without retrying
transfers or incrementing failure counts. The newest folder check wins; one
that overtakes an explicit repair still waiting for its folder takes over the
repair's right to lift any space hold, and nothing waits for the slow answer. A
full disk found by a download in the meantime still holds, as does a hold that
waits for the user. A permission failure below a writable
root requires an explicit folder action; a root probe cannot establish its repair.
Returning to the app is one such action (`recheckAfterReturn`: the foreground
coming back, or on desktop the window getting focus again): the hold is checked
once, and if it is still refused it waits for the user again, with no timed
rechecks and no repeated notification. A return during a folder move is
ignored, and another kind of problem found after the lift is announced again.

A finish intent whose file fails to read in startup recovery is kept, whatever
the error: its row stays queued with the reason, and no worker touches it until
a later recovery reads it, so it is never downloaded over. Downloads shows that
reason on the queued row, and a later hold does not replace it. A permission error on
one stored download, in recovery or when its queued row runs, while the folder
itself checks out says something about that file only: record and file stay
(never treated as deleted), a queued row for it fails, and nothing else is held.

One app notice is emitted per unresolved hold when
a download is requested (`downloadFolderNoticeProvider`, consumed by the shell);
startup detection alone does not issue that notice. Holds are rederived at
startup and require no database schema change.

**Missing is only deleted where the storage was seen.** A file that cannot be
found removes its permanent record only in app storage (on iOS, anywhere):
the cache prune, the playback source resolver, the queue's cache check and
server removal keep records that point into a user folder or an Android tree
(`mayForgetMissingDownload`). `DownloadService` judges those at startup, after
the folder check, and only for the active folder; records of another folder are
left alone, and neither startup normalization nor another folder choice moves
their files. The scan first collects what is missing, then looks at those files
once more between two further folder checks, so a drive that drops out during it,
even for a moment, loses nothing. In a filesystem folder a
missing file also has to be listed in the folder index (`.navis-downloads.sqlite`):
the mount point of an absent drive can hold an index and files of its own.
Downloads found but not listed are added to the index in the same scan. A custom
root that is empty apart from hidden files, while its index lists none of the
downloads recorded in it, is an unmounted mount point. It is held as `missing`,
and rescanning or choosing it is refused; a folder that was really emptied, index
included, looks the same, and the ways out are app storage or another folder.
Leaving a folder forgets only downloads whose files are there. When a folder is
chosen or rescanned, a file of a song whose recorded file cannot be reached
becomes its download (`_registeredFilesToAdopt`), which is how a moved or copied
folder is taken over: of several files the one with the recorded size and format
wins, the old file is never touched, and a record whose file is there stays.
While a record exists, an empty file is neither taken over nor indexed; nor is
one that is smaller than its index entry (by more than a sixteenth or 64 KiB
when its `NAVIS_SONG_ID` tag matches, as tagging can shrink a FLAC), or matched by title
alone without the index naming the song, unless it has the recorded size and
format. A larger file is fine: tags added later grow it, and Navis before 1.4
indexed FLACs before tagging them. A download the user asks
for replaces a record whose file is gone; an automatic one does not. Removing
downloads drops such a record too, except while the
active folder is away. A sign-out wipe deletes files only in app storage.

**Permanent artwork store.** `PermanentArtworkStore` keeps one 768 px copy of
each downloaded song's cover in `<app support>/artwork/permanent/<key>.<ext>`
(clone runs: inside the run root), named for its image signature, written
through a part file, and never a non-image payload. It is Navis-owned and
outside any user download folder, so it never becomes an import candidate.
Downloads and promotions store the cover; startup stores covers missing for
existing and adopted downloads (Wi-Fi only) and deletes covers no permanent
download uses; removing downloads prunes it, but never while a download's
song is missing from the library (a rebuild in progress). `CoverArtImage`
renders a stored cover (resized to the requested size): at refresh revision 0
whenever the cache has no entry for that size; at a bumped revision only when
the network load fails, so a refreshed cover still loads fresh online; and
always when there is no server connection. `PlaybackArtCache` copies it for
the system media controls. Reset
Caches and Clear Cover Art keep the store, like permanent downloads; a server
data reset clears it.

Interactive Linux sync presets in `tool/dev_app.sh` run against a disposable
diagnostics clone. The cloned database drops cached-file references, outbound
queues, and any copied custom download root. A desktop clone resolves every
`path_provider` directory inside its diagnostics root
(`CloneDiagnosticsPathProvider`, installed first in `main`), so its rolling
cache, cover-art and image caches, default permanent-download directory and
app-support state (window geometry, update check, What's New marker) are
separate from the primary profile, and testing first setup or a cache reset
cannot delete the primary profile's media. Initial offline/metered overrides are seeded before
the first sync decision; the authenticated diagnostics API can change them
while the scenario is running.

### Performance contracts

These rules keep the UI at 60 FPS and memory bounded with libraries of tens
of thousands of songs. `tool/perf_diagnostics.py` measures them (see
`docs/development/development-workflow.md`).

- Never load the whole songs table to pick a few rows. Use bounded DAO queries
  (`getSongsSorted`, `getRandomSongs`, `getSongsByIds`) or SQL aggregates.
- Local song search runs against `song_search_text`, a derived index of each
  song's normalized title, artist, and album. A row is current only while its
  `source` column equals the song's raw fields, so no song write path needs to
  maintain it: stale or missing rows are normalized by the search itself and
  rewritten by `scheduleSongSearchIndexRefresh`, which also runs from deferred
  startup maintenance. Normalization keeps letters and numbers from every script
  and folds Latin diacritics and common Arabic letter variants. The SQL
  prefilter requires each query token as an in-order subsequence, which every
  ranked match (exact, prefix, substring, token, fuzzy) satisfies, so ranking is
  unchanged. Since schema 87 each row also stores `match_title`, `match_artist`,
  and `match_album` in the `normalizeMetadata` form (rows without them count as
  stale). The `source` ends with `metadataKeyVersion`, so rows keyed by an older
  normalizer are stale for track matching and the same lazy refresh re-keys
  them; no migration is needed when the normalizer changes. Key version 3 folds
  half-width kana and composes dakuten/handakuten in both search text and
  matching keys. Search reads accept every key version (including pre-versioned
  sources) while raw metadata is unchanged, avoiding per-keystroke normalization
  of the whole library on the UI isolate. The background refresh still re-keys
  old rows, including `\u001f1` sources; old folding behavior remains until it
  finishes. Search returns ranked song rows before scheduling the stale-row
  check on the event queue; that check is skipped while a shared refresh runs,
  and failures are logged. Key version 4 repairs featured credits in square
  brackets and unclosed-bracket handling. `getTrackMatchCandidates` selects only
  songs that could match a list of external tracks (artist top songs,
  ListenBrainz recommendations) under `LocalTrackMatchSnapshot` rules: equal
  title keys, or artist keys that are equal, contain or are contained, or share
  a word. Artist keys shorter than two Unicode characters require equality in
  both the DAO and snapshot fallback. A snapshot built from those makes the same
  matches as one built from the whole library. Snapshot construction yields
  every 500 rows during candidate normalization and title indexing. Its artist
  fallback lazily caches rune lengths and multi-rune token sets per distinct
  normalized artist, tests each artist once per query, and filters the original
  candidate list to preserve row order. The DAO's artist rules are tested in
  `Isolate.run` with plain string keys and seed keys/tokens, once per distinct
  `match_artist` key (indexed, like `match_title`), not once per song. SQL stays
  unchanged, and matching songs are read through the two key indexes. Raw
  candidate rows are mapped to `SongsTableData` in order, yielding between
  chunks of `kLocalTrackMatcherSnapshotYieldChunkSize` (500), so large results
  do not block the UI isolate for the entire mapping pass;
  `debugTrackMatchCandidatesByFullScan` keeps the per-song query as the test
  reference. Candidate selection starts a refresh only when stale rows exist, or
  joins one already running, and waits at most two seconds. Fresh indexes
  trigger no refresh writes. Normalization runs in an isolate; a slow refresh
  keeps running in the background while matching includes safe stale-row
  candidates, as it does for concurrent changes or failed writes.
- Matching external metadata (Last.fm, ListenBrainz, LRCLIB, Subsonic
  search) to library songs, albums and artists uses two keys from
  `lib/src/utils/metadata_normalization.dart`. `normalizeMetadata` is the
  fuzzy key: it folds full-width ASCII, half-width kana and the ideographic
  space, composes kana voicing marks, and folds case, Latin
  diacritics and Arabic letter variants, drops parenthesized qualifiers and
  featured credits, and keeps letters and digits of every script, so
  Japanese, Korean, Arabic and accented titles get real keys.
  `normalizeMetadataKeepingEdition` is the same but keeps bracketed and
  " - " qualifiers. A bracket starting with "feat" or "ft" is a featured
  credit and is dropped; the trailing featuring rule applies only outside
  closed brackets (unclosed brackets do not mask credits), preserving
  locations such as "(Live at Ft. Worth)". "Wonder" and
  "Wonder (Japanese Version)" share a
  fuzzy key but not an edition key. Mastering and packaging qualifiers
  (remasters, bare years, deluxe/anniversary editions, explicit/clean,
  mono/stereo, album/single/original version, bonus track) are not
  editions and are dropped from it. Matchers (`pickBestTrackMatch`, Same
  Vibes mapping, LRCLIB, the exact library lookups behind player metadata
  navigation) prefer the candidate whose edition key equals the expected
  one. Same Vibes applies its minimum score before edition/availability
  tie-breaks. Within a matching edition, album navigation with artist context
  prefers an exact raw name, then the smallest id. Song navigation uses that
  tie-break only when candidates share a nonempty artist ID or album ID, so
  mastering duplicates stay usable. Name-only song namesakes across different
  identities and unfiltered edition ties return no match and leave navigation
  to the search fallback.
  Candidate edition keys are computed once on first access.
  `pickBestTrackMatch` drops another edition only when a passing
  same-edition candidate has at least as good artist and album scores, and
  never when that would turn a unique match ambiguous. Radio recording
  identity uses the edition key without spaces, computed once per song per
  batch. Changing `normalizeMetadata`
  output requires bumping `metadataKeyVersion`. Last.fm validates both its
  resolved artist and per-track credits with this Unicode-aware fuzzy key, so
  unrelated CJK names are rejected and Latin accents fold consistently. Empty
  normalized keys fall back to trimmed, case-insensitive raw equality,
  preserving symbol-only artists such as "!!!".
- Related-artist links and name-based artist navigation share a cached
  `LibraryArtistNameIndex`, invalidated by artist-table updates. Exact keys are
  tried first; a miss uses `looseArtistKey` to find candidates but links only
  one exact normalized candidate name. Loose comparison folds punctuation to
  word boundaries, preserves the word sequence, and permits a leading article or
  "&"/"and" difference. Joining or splitting words requires album corroboration
  in the Deezer resolver; "Black Star" cannot link "Blackstar" without that
  evidence. Bracketed words remain significant in loose links: "The Streets
  (UK)" may link "Streets UK", but cannot link "Streets". Different leading
  articles never match. Navigation requires one row on both exact and loose
  paths; duplicate rows are ambiguous. Related links may select the
  server/more-albums/id preference among duplicate rows of the single matching
  name group.
- The artist page reads its albums through `album_artist_index`, a derived table
  of each album's artist keys (`i:<id>` for the album artist and each credit,
  `n:<normalized name>` for a name-only album artist and each credited name),
  current only while its `source` equals the album's raw artist id, name, and
  credits plus `metadataKeyVersion`. Readers repair stale rows before querying,
  so no album write path maintains it. `watchArtistAlbumBuckets` re-reads only
  the artist's candidate albums (plus albums of the artist's songs) at most four
  times a second, classifies them with the same rules as before, and emits only
  changes; `getArtistPlaybackSnapshot` uses the same candidates.
- Per-song and per-page provider families (`songByIdProvider`,
  `songStarredProvider`, `songDownloadStateProvider`,
  `songPlaybackIndicatorStateProvider`, `pagedAlbumsProvider`, …) are
  auto-disposed. Row-level providers `select` their own entry from shared
  streams instead of opening one database watch per row.
- High-frequency values are published in bounded steps: sync progress through
  `LatestValueThrottle` (status and stage changes immediately, counts at most
  every 250 ms), download progress in whole-percent steps at most twice a
  second, and network usage records aggregated in memory and flushed every
  five seconds.
- Views derived from `cached_tracks` (cache stats, cached and downloaded id
  sets, cache types) emit only when their value changes, since most writes
  (a playback touch, download progress) leave them unchanged. The
  "Downloaded only" album and artist ids come from one join
  (`watchDownloadedContentIds`) instead of reloading every downloaded song
  on each write.
- Position ticks (5–10 Hz) are watched only by leaf widgets inside a
  `RepaintBoundary` (seek sliders, progress bars). The collapsed mobile Now
  Playing stays mounted under a disabled `TickerMode`, which pauses its
  animations and provider listeners.
- Database connections use WAL with `synchronous=NORMAL`, an 8 MiB page cache,
  in-memory temp storage, and a 64 MiB WAL size limit. Each connection waits
  for a held lock through a Dart busy handler bounded at 5 s (10 ms sleeps on
  Drift's database isolate) instead of `PRAGMA busy_timeout`: SQLite's
  `nanosleep` wait is cut short by the Dart profiler's SIGPROF in debug and
  profile builds on Linux (and by the same mechanism Android), so it gave up
  within about 30 ms, and
  the pragma would replace the handler. Deferred startup
  maintenance runs a bounded `PRAGMA optimize`. Reverse-lookup indexes cover
  `songs(artist_id)`, `play_queue_items(song_id)`, `playlist_songs(song_id)`,
  and starred songs.
- Response byte accounting uses Dio's received-byte count; Navidrome gzips
  JSON without `Content-Length`, and re-encoding the decoded body cost two full
  JSON encodes of every large page on the UI isolate.
- Native and OS payloads stay bounded whatever the queue size: the native
  player holds a released window of the queue, the system media session a
  window of about 100 songs, and every queue edit is one batched native call
  (see "Released queue window"). On Android the platform thread is the UI
  thread (merged threads are Flutter's default), so any per-song platform call
  blocks frames.
- Queue changes publish one snapshot with a queue id list that is reused until
  the queue changes, so snapshot comparisons and `queueProvider` are
  identity checks for unchanged queues. The app shell ignores queue-only
  snapshot changes, and queue rows are keyed by song id and occurrence so
  inserting or releasing songs elsewhere does not remount rows.

## Testing Strategy

Automated tests are only the first layer for runtime-affecting work. Completion
also requires launching Navis and repeating the app-API validation loop in
`docs/development/development-workflow.md` from a clean isolated state.

### Unit Tests
- Provider logic
- Data transformations
- Business rules

### Widget Tests
- Screen rendering
- User interactions
- State transitions

### Integration Tests
- End-to-end flows
- Multi-provider interactions
- Database + API + UI

See individual test files for examples.

### Sync snapshot write safety

Authoritative catalog and auxiliary responses require a present, typed response
container. Missing/malformed containers are failures, not empty snapshots.
Playlist mutation acknowledgements may legitimately omit a snapshot and retain
the protocol-compatible empty-success behavior.
Album detail replacement validates requested identity, unique track IDs, parent
membership and declared counts; unresolved detail retains committed tracks.
Validation compares the declared count with the complete wire response before
projecting canonical tracks. Explicit `isExternal=true` children may reference
their own remote album and are excluded from local membership. Targeted detail
also stores these children with provisional parents; catalog enumeration does
not import them as local entries. Missing provenance does not relax the parent
check. The album header retains the server's advertised count, which can include
remote references; stored local membership is a separate quantity.
Playlist detail validates counts and identities while allowing ordered duplicates.
Canonical writes route external metadata to provisional references; incremental
artist discovery does not schedule external albums for catalog hydration.

Server snapshot writes read pending annotation actions and local mutation markers
inside the commit transaction. A local like, unlike or rating newer than the
snapshot keeps its current value, including after successful outbox delivery.
`StarSyncDao.removeAction` journals the delivered action in the same transaction as
the queue-row delete, so a run that read the server before delivery still finds
either the queue row or the journal row.
The latest mutation marker per entity/field is retained across concurrent snapshots.
Canonical and provisional metadata upserts omit primary-key assignments from
their conflict-update clauses. Reassigning an unchanged artist/album/song ID
still makes SQLite recheck child foreign keys; metadata refresh must not invoke
identity changes. Inserts keep their IDs, and actual identity remapping remains
the responsibility of `SongIdentityDao`.
Recently Added reconciliation reads only canonical album IDs and existing ranks,
rather than decoding full album metadata. Both full replacement and bounded
prefix merging preserve their existing ordering rules and skip unchanged writes.
Album reconciliation defers cache unlinking until commit; callers composing an
outer transaction supply the deferred path collection and clean it after that
outer transaction succeeds. Full repair retains its separate confirmation and
atomic promotion contracts.

Promotion progress separates classification (`validatingCandidate`, candidate
status `ready`), publication (`applyingCandidate`, status `applying`) and
post-commit cleanup (`cleaningCandidate`, with the active candidate cleared).
Diagnostics also report separate bounded build, raster and vsync-to-raster-finish
frame windows alongside the historical build-plus-raster sum. These are engine
timings, not a hardware dropped-frame count.
Database-canary phase samples therefore distinguish those intervals. Historical
reports emitted before this separation labelled all three as `applying` and
cannot isolate a transaction stall. Persisted apply duration is sampled inside
the publication transaction; it excludes final ledger/commit overhead.

Sync execution uses a per-server lease for catalog and targeted writes. An opaque,
non-reused owner token is carried through the execution's async scope. The SQL
interceptor validates it while acquiring SQLite's writer lock before mutation,
and checks ownership again before transaction commit. This covers DAO
batches, custom statements, hidden candidates, publication and durable progress;
a late response from a replaced owner cannot publish. Nested writes roll back
with their outer transaction. Recovery and provider-reset writes use the same
fence. Heartbeat loss also cancels transport. Ordinary playback and local user
edits execute outside the sync scope. This uses the existing lease schema; token
equality plus the database writer lock provides fencing without a new counter.
Ownership, not expiry, is liveness for the owner: the heartbeat, the fence's
lock check and the commit check all match on the token alone, and the heartbeat
and the fence's renewal re-arm `expires_at`. Expiry only gates *takeover*: a
takeover is one UPSERT under the writer lock that replaces the token, so after
it the old owner's next heartbeat or write sees a foreign token and fails. A
local stall (slow disk, busy DB) that outlasts the TTL without a takeover
therefore no longer cancels or fails the run. A run whose lease really was taken
over ends through the coordinator's `SyncLeaseLostException` catch (the
engine's own ledger write is fenced too, so the exception escapes it):
`deferred` with reason `leaseHeld` and `failureCategory` null. The work is
requeued, no failure is counted and nothing is shown. A heartbeat or release
that times out on the writer lock (`isDatabaseLockTimeout`) proves nothing about
ownership: the heartbeat skips that beat (the fence still checks the lease on
every write) and the release leaves the lease to expire through its TTL, so
neither cancels the run nor replaces its result or error. A swallowed release
timeout leaves the lease held until its TTL (10 min by default,
`_defaultExecutionLeaseTtl`), so the next run, including a manual repair,
reports `deferred`/`leaseHeld` until then; the automatic path reschedules after
lease expiry. Any other heartbeat error or a clean "not owner" still cancels,
and other release errors propagate.

Ownership and hand-off. A live lease blocks every other acquirer except one
case: a `foreground` acquirer takes over a live `androidWorker` lease (the SQL
condition in `acquireExecutionLease`), so opening the app never waits for a
background pass. Foreground against foreground, and a worker against anyone,
still get `leaseHeld` until expiry. Whenever an acquire replaces another token
(preemption or expiry; not a clean release, which deletes the row, nor a
same-token re-acquire), the same transaction requeues that server's `running`
work rows (checkpoint, attempt count, `not_before` and error type unchanged),
returns `running` run requests to `queued` and marks their attempts
`recovered`. The fenced-out owner's next write throws `SyncLeaseLostException`,
its heartbeat cancels transport, and it reports `leaseHeld`; `completeSyncRun`
ignores a recovered attempt and never lets a caller without an attempt finish
a request someone else is running, so the old owner cannot write a shared
request's outcome. The new owner continues from committed progress: page
checkpoints, the resumable candidate generation (boundary pages re-verified),
`applying` promotion, and pending-hydration markers. A foreground coordinator
that has not yet recovered this process takes over in its recovery step and
resumes the requeued catalog work in the same request; an already-recovered one
plans first, runs its own plan, and the requeued catalog work runs on the next
catalog check. An acquire that times out on another connection's writer lock
(for example a long worker promotion) is reported as `leaseHeld`, not as a
failed run.

Schema v74 extends `star_sync_queue` into a durable annotation outbox with a field
(`star` or `rating`), attempt count, next retry time and safe failure category.
Migration preserves existing star/unstar rows. Local favorite/rating writes and
the queued version commit in one transaction through `StarSyncDao`; replacing a
field allocates a new row ID, so an older acknowledgement cannot remove it.
Star and rating intents for the same item coexist. Snapshot application protects
pending ratings as well as favorites.

`AnnotationSyncDispatcher` is the sole production API writer for likes/ratings.
The shared Riverpod instance starts with audio initialization or the shell,
serializes delivery, observes queue changes, and schedules persisted backoff
without requiring a connectivity transition. Authentication failures remain
queued and are released on session change. Rows that could not reach their
server (a connection failure, or a 502/503/504/520-524/530 without Retry-After)
are released when it comes online again or the active address changes, so a like
does not sit out its backoff; other errors remain retryable rather than silently
dropping intent. No stored wait outlasts its normal maximum, so a clock set back cannot
stretch it: each pass makes a row due when it waits more than an hour, or a day
after an authentication failure. A server's `Retry-After` beyond an hour is kept
as sent. Because nothing pings while online, such a failure asks the
reachability controller for one check per pass. A connection failure ends that
server's pass; gateway errors end it only after three in a row. Each acknowledgement checks client/account
identity. A like, rating or server play goes only to the server that owns its
item (`sourceForProvider`). A row with no connected owner waits unchanged and
lets later rows through. A sign-in or connection failure stops only that
server for the pass, and so does a dead ping after a refused play. Diagnostics
builds disable transmission of copied annotations. ID3 album and artist favorite
writes use `albumId` and `artistId`; songs use `id`.

Playlist edits, the playlist page and the mixes follow the same owner rule. A
change to an existing playlist, or a mix seed's request, goes to its owner or
nowhere; a playlist without one is never reported gone. A new playlist and a
save on the server use the connected profile, leave out other servers' songs
and count them as not saved. A device playlist with songs left out stays on the
device, and saving it again after a complete save creates a new server playlist
instead of replacing the first.

#### Sync execution ceilings and track-verification age

Coordinated runs own an async request scope shared with the Subsonic transport.
Endpoint admission, actual retry attempts, byte counts, concurrency and elapsed
limits belong to that scope; unrelated UI traffic is excluded. Automatic passes
have a 30-second, 96-request, 32-album-detail and 32-MiB ceiling (three concurrent
requests). Manual discovery has 60 seconds, 200 requests, 64 details and 64 MiB,
with 16 MiB per response. A playlist and the likes are one unpaged answer each
(over 16 MiB from about 12,000 songs), so on unmetered networks their targets
have 64 MiB per response, 256 MiB and three minutes; metered networks keep 16 and
32 MiB. A playlist page with nothing stored whose answer stopped at a limit
offers Retry, never "No Tracks";
initial/repair snapshots, and the scan-triggered snapshot, have ten minutes and 512 MiB. Limits defer persisted work
without discarding committed hydration batches. Long Retry-After responses are
scheduled through durable retry state.
The engine obeys the admitted execution plan even when a safely promoted partial
catalog has no full-completion timestamp. Only a plan granting a broad snapshot
can start one; an incremental continuation cannot expand into first-time scanning.

Schema v75 adds `albums.songs_verified_at`. Eligible unmetered catalog passes
verify up to 16 oldest track snapshots aged seven days or unknown. Complete detail
or candidate-song snapshots advance the date; headers and carried-forward local
tracks do not. With a stable catalog and successful eligible checks, full coverage
is bounded by seven days plus `ceil(album_count / 16)` eligible intervals. Offline,
playback deferral, metered policy, failures or competing discovery work extend
wall-clock coverage. Deliberate typed repair verifies tracks omitted by the bulk
index rather than accepting matching album headers as evidence.

Explicit current external-source observations may reclassify previously polluted
canonical IDs through `repairExternalSourceEvidence`, which supports dry-run
counts and records aggregate apply counts. It changes membership flags, retaining
rows, references and files. Prefix inference alone does not authorize this repair.
Deletion confirmation requires a fresh second snapshot and the same exact removed
identities; interrupted candidates also revalidate saved page boundaries.

Schema v76 keys playlist membership by `(playlist_id, sort_order)`, preserving
repeated tracks and ordered occurrences. Migration retains all legacy membership
rows in a deterministic order; song identity remapping updates every occurrence
in place. A separate singleton annotation-dispatch lease serializes outbound
writers across app processes. A lease
further ahead than twice its lifetime (a clock set back) can be taken over. The one-minute lease renews every ten seconds;
acknowledgement and failure bookkeeping recheck ownership under SQLite's writer
transaction. Process death leaves persisted intent for a later owner. This lease
is independent of catalog sync so local annotations remain responsive during it.

Schema 104 adds the shared persistence foundation for device-only playlists
and radio stations; their creation and editing UI are separate follow-ups.
`playlists.is_local` defaults to false, preserving existing server rows, and
nullable `playlists.read_only` reserves the OpenSubsonic ownership hint.
`local_radio_stations` stores a text primary key (`local:<uuid>`), name, stream
URL and nullable homepage URL, with no timestamps. The guarded 103→104 step
adds missing columns and creates the station table only if absent; shipped
schema 103 is unchanged. `app_settings.playlist_create_on_server` defaults to
true and is decoded into settings for the later sticky create-dialog switch;
its targeted writer and offline UI behavior belong to that follow-up.

| Event | Server playlists | Device playlists | Device radio stations |
|---|---|---|---|
| Library reset (upgrade, required rebuild, manual cache reset) | Headers kept; contents re-fetched | Headers and ordered entries kept | Kept |
| Sign out, keep data | Kept | Kept | Kept |
| Sign out and clear local data, or diagnostics server-data reset | Deleted | Deleted | Deleted |
| App upgrade | Kept | Kept | Kept |

Server playlist reconciliation and its existing-header lookup exclude local
rows, including an empty server response. Library resets preserve device
playlist songs through the same provisional/`pendingRebuild` path as queued
songs, retaining their parent metadata. Confirmed server absence and provisional
metadata garbage collection already treat all playlist entries as owned
references; song identity remapping updates every ordered occurrence.
`ServerDataResetService` deletes all playlist entries, playlist headers and
device stations together, and the derived indexes that hold library text
(`song_search_text`, `album_artist_index`, `song_genre_index`) and the
Unavailable Items entries, which save titles. Both settings
sign-out and playback-recovery clear-data confirmations explicitly include
device playlists and stations, and say that downloads in a folder the user chose
stay there.

The radio backend exposes device stations through `LocalRadioStationDao` and
`localRadioStationsProvider`, mapping the rows to the existing
`InternetRadioStation` model. Inserts generate `local:<uuid>` IDs; the live list
sorts names without case sensitivity. `RadioStationActions` owns local/server
save and delete routing, trims names and URLs, requires a non-empty name, and
accepts only absolute HTTP(S) stream/homepage URLs with a host. Empty homepages
clear the stored value. Local edits leave playback and the server list alone;
successful server mutations invalidate `radioStationsProvider` and failures
propagate to the caller. Server creation disables transport retries to avoid
duplicate stations. Requests spell the homepage parameter `homepageUrl`, while
responses use `homePageUrl`. `serverUserIsAdminProvider` checks the connected
username through `getUser.adminRole`; no connection or any lookup failure yields
false, with lookup failures logged at info level without request details.

The Library Radio tab lists device stations under "On this device" and server
stations under "On your server"; the headers appear only when device stations
exist, so a server-only library looks as before, and the type filter covers both
sections. While server stations load, device stations hidden by the filter
show the filtered-empty state with its clear-filter action. A server load failure
keeps the device section and adds an inline retry row. The toolbar's Add Station plus (a labelled button on desktop) and the empty state open the editor
(`radio_station_dialogs.dart`). Long-press or secondary-click on a card offers
Edit and Delete only for device stations or when `serverUserIsAdminProvider`
is true; otherwise it does nothing. The editor shows inline errors from the
actions' validation, and "Save on Server" appears only to admins while the
server radio list loaded (default off): when adding it picks the destination,
when editing a device station it moves it (`save(moveToServer: true)` snapshots
station ids, creates the server station, resolves exactly one new matching id
(name and stream URL) through `getInternetRadioStations`, then compares the original device name,
stream URL and homepage in the deletion transaction). Concurrent edits preserve
the device row and show "Station changed while saving; the device copy was kept";
otherwise the row is deleted. The shared create recovery prevents concurrent creates and resolves uncertain outcomes on
retry; ambiguity, lookup failure, or a definite create failure keeps the device
row and reports the failure. The move is one-way: server stations never come
back to the device. Deleting shows the station's name, stream and homepage URLs
and where it is stored. Save failures appear inline inside the editor, retain
all entered values, and clear on the next attempt or edit. Delete failures show
an error notice.

Incremental artist metadata and its traversal cursor commit together before
track hydration. A budget interruption retains completed artists and requeues
failed/unstarted IDs; automatic/manual artist passes additionally cap at 24/48.
Cancellation waits for auxiliary cleanup and prevents later auxiliary domains
from starting. A completed run ignores a late heartbeat result, so it cannot
cancel a newer operation. Diagnostics endpoint accounting comes from the
operation's immutable state, including while status is polled.

The Android network-cost MethodChannel is registered on both the activity and
headless worker messengers through `registerNetworkCostChannel`. Headless sync
therefore receives the same `ConnectivityManager.isActiveNetworkMetered` value
as foreground sync; a missing native bridge still fails conservatively. Worker
engine teardown removes its handler.

Catalog hydration counts and ID selectors exclude provisional and external
references. Explicit remote detail hydration remains available outside that
catalog backlog. Newest discoveries follow explicit user priorities and precede
older pending details; bounded DAO reads preserve caller order before limiting.
A due automatic discovery interval takes precedence over old targeted hydration,
while checks inside the interval can continue pending-only work.

Album/artist header timestamp comparisons use Drift's whole-second storage
precision. Newest-feed header discrepancies only invalidate track hydration when
the album is new/unhydrated or track-relevant fields change. Rating,
play-count and creation-date updates alone preserve verified tracks; independent
age-based verification still covers song-only metadata changes.

### Sync cancellation drain

`LibrarySyncController.cancelAndWait` drains startup work, the engine, automatic
check completion (including its durable next-deadline write), timer-arm and
schedule-reset tasks, persisted-state loading, and Android schedule reconciliation
before returning. Cancellation suppresses automatic rearming and Android
reconciliation until the session's existing restart path enables them again.
Sign-out then cancels native Android work before clearing server data and
credentials. The drained controller forgets its scheduled profile, so the later
config-null notification does not launch a second cancellation status write.
Sync-state upserts, including automatic deadlines and Android worker/scheduler
observations, select an existing server parent in the same SQL statement; a late
write for a deleted server is a no-op. Diagnostics shutdown and sign-out use this
barrier before database disposal or profile deletion; synchronous provider
disposal alone cannot await these owners.

### Android SAF availability during service-first playback

The private tracked `navis_android_storage` Flutter plugin registers a read-only
`com.navis.app/permanent_download_playback` channel on every Android engine.
`AndroidSafStorage.exists` uses it to query an already granted content document
with application context. The same channel serves ranged reads (`length`,
`read`, at most 1 MiB per call) of a granted document, on a background task
queue so no read runs on the main thread: `AndroidSafStorage.openRead` feeds the
cast proxy (`CastMediaSession.registerContent`) so an SAF permanent download can
be cast with seeking and no temp copy. It works when the canonical audio_service service
creates an engine before MainActivity and preserves permanent-download priority.
This does not eagerly create an engine, launch UI, request storage permissions,
or probe writable access. Folder management, import and write operations remain
on the activity-owned storage channel. Android native generated registration is
produced by Flutter; it is not edited manually.

### Menu pickers (DD1)

A choice that changes the view in place (Library and genre sorts, the equalizer
quick-panel preset, the Playback preset, an EQ band's filter type) opens an
app-style menu from `NavisMenuPicker` (`common_widgets/navis_menu_picker.dart`):
a tonal "Sort: Name ▾" pill (or, `NavisMenuPickerStyle.field`, a 56 dp filled
field), a `MenuAnchor` panel that scrolls past 320 dp and checks the current
option (rows span the trigger width for `expand` and `field` pickers), half-strength when disabled, read out as one button "Label: Value". A
choice that changes a *setting* opens the choice sheet instead
(`showSettingsChoiceSheet`). Material `DropdownButton`/`DropdownMenu` are not
used in `lib/` (`test/src/common_widgets/no_dropdown_pickers_test.dart`).

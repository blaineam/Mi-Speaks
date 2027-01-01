# Changelog

All notable changes to Mi Speaks are documented here.

## [2.1.4] — Unreleased

### Security

- Plan purchases: refunds are noticed, a purchase stays valid after Apple's signing certificate expires, and
  receipts must carry Apple's App Store marks.

### Privacy

- The app's privacy manifest now lists every system API it uses, for the app and its extensions.

### Changed

- A new plans screen. It shows what Premium gives you as pictures, with the
  price, trial and renewal terms from the App Store always in view, and Miller
  Suite and Ultimate on the same screen.
- A small gem beside the title leads to the plans. It stays away from the text
  and the playback controls, never moves, and turns into a gray outline once
  Premium is on.
- The plans screen no longer waits forever when the App Store does not answer.
- The first listen of three minutes or more earns the first Premium offer, after
  it ends. Repeats are as before: weeks apart, three in all, never to anyone who
  paid.

## [2.1.2] - 2026-12-26

### Added

- Miller Suite: a Miller Suite or Ultimate subscription, or the one-time Ultimate
  Lifetime, now also unlocks Premium in Mi Speaks. It adds to your own Premium
  purchase (Monthly, Yearly or Lifetime) and never replaces or removes it. The
  Premium screen's "Miller Suite" row opens the plans, or shows the status and a
  manage-subscription link when the Suite provides your Premium.
- The plans screen sells the Ultimate Lifetime as its own one-time card next to
  Mi Speaks' Premium Lifetime. Prices come from the App Store.
- Premium can be opened any time from Help, not only from a locked feature.
- Premium shows itself, rarely: someone who has listened five times for three
  minutes or more on three different days and has bought nothing sees it once,
  when nothing is being read. Three times in all, weeks apart, never to anyone
  who paid.

### Changed

- The Premium crown and the watch player icon no longer use orange or yellow.
- Everyone who bought Premium keeps it. Mi Speaks was always a free download, so
  no one gains or loses Premium because of the version they first installed.

### Fixed

- The App Store review request can now appear. It needed three finished listens
  but only ever counted one, and only for Premium users. Everyone who keeps
  listening is now asked the same way, after reading ends.
- The Premium offer counts a whole listen. It measured each spoken sentence on
  its own, and Studio voices not at all, so it could not appear.

## [2.1.1] — 2026-12-09

### Security

- Studio voice packs are now checked against pinned SHA-256 digests when
  downloaded, like the model and config already were.
- Hardened Ari narration job handling and Apple Watch pack header parsing.
- Studio voice ids are now only accepted when every blend component is a real
  catalog voice, so an id from outside the app cannot steer a file path.
- Apple Watch Studio packs are rejected when a clip's offset or length falls
  outside the file, instead of crashing or reading a huge buffer.
- Ari narration requests over 200,000 characters (or a 2 MB job file) are
  refused.
- Voice packs copied from the Apple-hosted asset pack are now verified too, and
  the voice-fetch script checks every pack against the pinned digests.

### Free trial on the Yearly plan only

- The 7-day free trial now belongs to the **Yearly** plan only; **Monthly** has no
  trial (owner rule 2026-12-13). The paywall is StoreKit's own subscription view,
  so it shows the trial badge only where the App Store offers one. The local
  `Mi Speaks.storekit` fixture and the StoreKit test now match, and the store
  copy (all nine languages) says the trial is on Yearly. Existing subscribers and
  anyone already in a trial are not affected.

### Free trial on the Yearly plan only

- The 7-day free trial now belongs to the **Yearly** plan only; **Monthly** has no
  trial (owner rule 2026-12-13). The paywall is StoreKit's own subscription view,
  so it shows the trial badge only where the App Store offers one. The local
  `Mi Speaks.storekit` fixture and the StoreKit test now match, and the store
  copy (all nine languages) says the trial is on Yearly. Existing subscribers and
  anyone already in a trial are not affected.

## [2.1.0] - 2026-11-30

### ElevenLabs voices (Premium)

- **Read aloud in your own ElevenLabs voices**, with your own API key and
  credits. The key stays in this device's Keychain. Nothing is sent until you
  allow it, after being told what is sent. Every other voice still reads on
  the device. Part of Premium.
- Words highlight as they are spoken.
- **Audio is made as you listen**, only a few passages ahead, and saved, so
  hearing a passage again uses no credits. The reader shows how many
  characters of the document are not saved yet. Saved audio can be deleted,
  and the oldest is removed above 1 GB.
- **A failure never skips text.** If credits run out or ElevenLabs can't be
  reached, reading carries on from the same passage in a system voice and the
  reader says why.
- Audio export isn't available with ElevenLabs voices.

## [2.0.6] - 2026-10-14

### Layout

- **Optimized for iPhone Duo.** On the unfolded inner display Mi Speaks now
  uses a two-column layout (below), and the App Store listing carries iPhone
  Duo screenshots in all nine languages.

- **Wide canvases use two columns, reader on the right.** On the iPhone Duo's
  unfolded panel, iPad landscape and a wide Mac window a 360pt left column
  holds the logo, the better-voices banner and compact labeled controls in three
  groups sized from the column height so everything is visible at once (it
  scrolls only at large Dynamic Type): a two-column grid of tiles for Library, Import PDF, Scan Text and Edit with a
  separate red Clear Text button; Voice (Select Voice and Playback Speed side by side,
  then a full-width Prepare Full Document button); and Playback
  (a full-width Play/Pause button, then one row of Export, Attach PDF,
  page view, Chapters and Help tiles). The text, sentence list, page view or editor, with the progress
  slider and sentence count under it, fills the rest of the width on the right,
  inside the trailing safe area. Decided from the size the view is given
  (`PlayLayout.isWide`), not the size class. Phone, portrait and Duo-cover
  layouts are unchanged.

## [2.0.5] — One name for Studio Voices, and a localized listing

### Translations

- **Studio Voices now carry one name throughout the German and Brazilian
  Portuguese app.** German mixed "Studio Voices" and "Studio-Stimmen", and
  Portuguese mixed "Studio Voices" and "Vozes Studio", sometimes on the same
  screen; both now use the name the App Store listing uses (19 strings).

### App Store listing

- Screenshots are captured again in all nine listing languages, on iPhone,
  iPad and Apple Watch, including the two night-mode shots that only the
  English listing had. The simulator itself now runs in each language, so the
  iPad status bar's date is localized too, and the capture waits for a still
  frame instead of a fixed delay — a slow machine had caught the Studio
  warm-up spinner and a mid-animation Dynamic Island.
- The demo book in the page and chapter shots is translated (its opening page,
  chapter titles and chapter labels), and the watch shots show the translated
  demo library they were always meant to.
- The staged Premium entitlement in screenshot mode (simulator only) no longer
  loses a race with StoreKit's refresh, which had put the paywall note in the
  voice picker.
- The obsolete 5.5-inch iPhone and 12.9-inch (2nd generation) iPad sets are
  gone from the listing: they showed the 1.x app, in English only, and no
  device of either size can run the current iOS.
- Subtitle "Read aloud, fully offline", and the description labels every
  Premium feature as an in-app purchase, in all nine languages.

## [2.0.4] — The voice model downloads once

### Studio Voices

- **The Studio Voices model is downloaded once and kept, instead of again
  after every app update.** It had been an On-Demand Resource, and ODR ties a
  pack to an app *version* — Apple's own words are that the system "does not
  have any notion of understanding whether the files in an asset pack are
  identical across app versions" — so all 325 MB came down again after every
  single update, even though not a byte of it had changed. It is an
  Apple-hosted Background Assets pack now, versioned independently of the app
  and fetched once. ODR is also deprecated as of iOS 27, so this was coming
  regardless.
- Progress while it downloads is now real byte counts. ODR reported only a
  fraction, which had to be scaled against a hardcoded 325 MB, so the numbers
  shown were an estimate; they are measured now.
- The HuggingFace mirror remains the fallback, unchanged, for a build whose
  asset pack has not finished processing yet.

## [2.0.1] — Studio Voices on Apple Watch

### Studio voices on Apple Watch

- **A document prepared on iPhone now reads on Apple Watch in the same
  Studio voice.** The watch can't run the Studio engine, so the phone sends
  the audio it already made: when a document finishes preparing, it is
  re-encoded as AAC (about a tenth of the size) and sent to the watch in the
  background. Nothing to switch on.
- Documents prepared before this update are sent the next time Mi Speaks
  opens, and so is anything the watch reports it has lost.
- The watch shows "Studio Voice · Heart" (or whichever voice) while it reads
  from synced audio, keeps the word highlight in step, and still follows its
  own speed setting. A passage that wasn't synced — the document was edited
  after preparing, say — is read in the watch's own voice.
- Synced audio is dropped when its document is deleted, and the least
  recently played documents give way once the watch holds 500 MB.
- **See and control the sync.** Each library row shows whether the document
  is on Apple Watch, being sent (with progress), waiting for the watch, or
  failed. Its menu can send it, stop a send, retry, or remove it from the
  watch — a document you stop or remove isn't sent again until you send it.
  Storage lists everything on the watch with its size, and can clear it all.
- **Remove Studio audio on the watch itself** by swiping a speech in the
  watch's list. Synced speeches show their Studio voice there.

### A library you can manage

- **Long-press a speech** to see what's kept for it and how much space it
  takes — prepared audio (and in which voice), its PDF, its copy on Apple
  Watch — and to act on each: prepare or resume preparing, stop, remove
  prepared audio, attach or remove the PDF.
- Rows show the same at a glance: a PDF mark, the prepared voice or
  progress, and the Apple Watch state.
- **Storage is one tap from the library** instead of being buried in Help.

## [2.0.0] — Studio Voices

Mi Speaks 2. Neural voices that run entirely on device, PDF page view with
read-along highlighting, chapter navigation, and a free tier that finally lets
someone evaluate the app before paying for it.



### No crash when the library changes on another device

- iCloud announces a library change from a background thread, and the
  library received it on a path that Swift 6 requires to run on the main
  thread — so the app crashed whenever a change arrived from another device.
  The change is now taken in on the main thread.

### Sharing a PDF to Mi Speaks opens the PDF

- **A PDF shared from another app now arrives as the PDF** — page view,
  word highlighting and chapters — exactly as if it had been opened from
  Files. The share extension used to pull the text out and discard the
  document, and cut long books off at 500,000 characters.
- **No more "Error: Could not decode page." document.** Apps sharing a PDF
  often attach its web address too, and the extension fetched that address as
  a web page, failed to read a PDF as text, and saved the error message as a
  second document — which then opened instead of the PDF. A shared PDF's
  address is no longer fetched, a link that turns out to be a PDF is kept as
  a PDF, and a page that can't be read is reported instead of saved.
- **Sharing while Mi Speaks isn't running no longer loses what you shared.**
  Starting the app drained the share queue and threw the result away before
  the reader looked for it, so a share to a closed app simply vanished.
- An imported PDF that the free library has no room for now opens as a
  document of its own, instead of replacing the page view and chapters of the
  document that was open before it.

### Long sentences stay whole

- Passages are now bounded at about ten seconds of speech, up from seven, and
  when a sentence is longer than that it is split at a comma, semicolon, colon
  or dash — where a reader pauses — rather than at whatever space or page edge
  fit. At seven seconds, any sentence over about 110 characters showed as two
  rows with a pause in the middle; in a Sherlock Holmes collection, cuts at a
  bare line break fell from about 2,370 to about 145.

### Tables of contents read as entries, not dots

- Every "dot, space" ended a sentence, so the dot leaders in a book's table of
  contents (`Chapter 1 . . . . . . 5`) became hundreds of one-dot passages. In
  one book that was 636 of them: the reader showed a column of lone dots where
  the text should be, and each dot was spoken — or rendered — on its own.
  Leader dots no longer end a passage, anything left with no letters or digits
  joins its neighbour, and leader dots don't count toward a passage's spoken
  length, so each entry stays whole with its page number. The same book now
  has no dot-only passages, and its first story begins exactly where its
  outline says. An ordinary ellipsis still ends a sentence.

### Listening never stops with the screen off

- **An unprepared passage now plays in a system voice instead of stopping.**
  Studio audio can only be generated while Mi Speaks is on screen, so with the
  screen off, reaching a passage that hadn't been prepared used to end the
  listen. Reading now carries on in your system voice — the last one you
  chose, or failing that the best-sounding voice installed in the Studio
  voice's accent. The Studio voice stays selected, so the next Play from the
  app is Studio again. Lock-screen skips go anywhere, for the same reason.
- **Mi Speaks then suggests preparing the document.** The next time you open
  it, the reader says which voice filled in and offers to prepare the document
  so the Studio voice reads all of it next time. Preparing, finishing a
  preparation some other way, or dismissing the suggestion clears it.

### A prepared document stays prepared

- **Listening to a prepared document no longer deletes its preparation.**
  While playing, the reader frees passages it has moved past — and for a
  prepared document those were the preparation's own files. Every passage you
  listened to lost its prepared audio, so skipping back to one found nothing
  and stalled, and a "prepared" document gradually needed preparing again. The
  reader now only deletes audio it generated itself, and a passage whose audio
  is missing is no longer counted as prepared: it is offered for preparation
  again, and the lock screen won't skip to it in the meantime.
- **A prepared document repairs itself as you listen.** When the reader
  generates a passage the preparation is missing, it now keeps it in the
  preparation. Documents that were never prepared don't gain any storage.

- **Prepared audio is now matched by the words each clip speaks, not by its
  position.** It used to be filed under a key that hashed the whole document
  and the version of the sentence splitter, so editing one word — or an update
  that changed how text is divided into passages — silently discarded the
  entire preparation, which can be an hour of rendering. Now an edit
  re-prepares only the passages that changed, and a change to splitting
  re-prepares only passages whose boundaries moved.
- **Existing preparations are carried forward** the first time each document
  is opened, rather than thrown away. Where the old files can't be matched to
  today's text with certainty, they are left on disk untouched rather than
  guessed at.
- **"Ready — plays with the screen off" survives a relaunch.** It used to exist
  only in the session that did the preparing, so a fully prepared document
  offered "Prepare Full Document" again after any relaunch or update. The
  reader now checks what is on disk, and a partly prepared document offers
  Resume.

### Tapping a new spot mid-read jumps there with Studio Voices

- A tap while a passage was being prepared left the reader stuck until it was
  paused and restarted. The jump asked for the new passage while the old one
  was still being generated, which was refused; the old one then finished,
  saw it was no longer wanted, and discarded itself without asking for the new
  one. Nothing ever did. The discarded work now hands straight over to the new
  position, so tapping around a PDF mid-read works the way it does with system
  voices.

### Lock screen and Control Center

- **Cover art.** The app icon now shows instead of an empty square, and
  the title is the chapter being read (or the document's first line) rather
  than just "Mi Speaks".
- **Skip by chapter, then by passage.** The skip buttons move to the next
  chapter, or back — to the start of the current chapter, then to the one
  before on a second press, the way a music player does. Where there is no
  chapter to go to (none detected, past the last one, or one whose audio isn't
  available from the lock screen) they move by passage instead, so they always
  do something.
- **The lock screen follows the chapter menu.** Its skip buttons and title use
  exactly the chapters the menu lists, whenever there are at least two. The
  title changes as soon as reading crosses into the next chapter, including
  one that begins partway through a passage. With no chapters (or just one,
  which is the document's title), the title is the passage being read, so it
  moves with every skip, and the document's name shows beneath it.
- **A heading wrapped over several lines is one chapter.** Heading detection
  worked line by line, so a large title set over four lines appeared as four
  chapters in the menu — and the lock screen named the last of them for the
  whole document. Lines that directly continue a heading are now joined, both
  for new imports and for documents already in the library.
- Playback controls were registered again on every Play, so after a few plays
  one tap on the lock screen's pause fired pause several times. They are now
  registered once.

### Landscape

- On a phone held sideways, the large logo header is replaced by a small mark
  in the control row, the top controls match the size of the transport row,
  and the reading text no longer draws underneath the controls.

### Launch no longer waits on the speech service

- Checking whether to suggest better voices asked the system for its voice
  list on the main thread during the first frame. That call waits until the
  speech service answers, so when the service was slow the app did not finish
  launching. It now runs in the background.

### Studio Voices actually play in the shipping build

- **Every Release build had Studio Voices switched off, with no way to turn
  them on.** The enable flag was a staged-rollout gate that defaulted off in
  Release and on in Debug, meant to be flipped at launch, and nothing in the
  app ever wrote it. The voice picker and the previews don't consult it, so a
  subscriber could pick Bella, hear her preview, press Play, and get the system
  voice without a word of explanation. Every development build masked it. It
  now defaults on in every configuration, and a test fails if the default ever
  branches on the build configuration again.
- Because the same gate also refused the launch warm-up, the engine was cold
  on every first Play. It now warms at launch in under a second.

### Tapping a word reads that word

- Playback began at the start of the passage containing the tap, so tapping
  mid-passage read from its first word and highlighted a word near the tap
  rather than the one tapped. The clips already carry per-word timings; a tap
  now starts at the tapped word's own time.
- PDFKit reports the exact character under the finger, which is mid-word for
  most taps. A tap now snaps to the start of that word, and a tap in the gap
  between two words takes the one after it.

### Tapping a word in the PDF no longer crashes the app

- PDFKit reports "no character under this point" two different ways depending
  on the path it takes: `-1`, and `NSNotFound`. Only the first was handled, and
  `NSNotFound` is `Int.max`, so the offset arithmetic **overflowed and trapped
  on the main thread** — the app closed instantly. Taps that landed on a word
  worked, taps in a margin were correctly ignored, and taps in the gap between
  two words killed it, which is why it looked intermittent.

### Reading starts promptly, and tapping around cannot strand it

- **A cancelled render was remembered as a failure.** The render-ahead buffer
  skips sentences it has recorded as failed for the rest of the session, so a
  cancellation left the playhead on a sentence that would never be rendered and
  never retried: playback went permanently silent. Every seek cancels a render,
  so a few taps were enough to strand whatever the reader landed on. A
  cancellation is now transient, like the app losing the foreground.
- **Render units are bounded by how long they take to SPEAK, not by how many
  characters they contain.** Measured against Kokoro, audio duration is 0.062s
  per phoneme within ±5% across prose, tables, addresses and account numbers —
  but seconds-per-character ranges from 0.061 for prose to 0.254 for an account
  number, a fourfold spread, because "142.87" is spoken as "one hundred
  forty-two point eight seven". A utility bill was therefore a single
  26-second render unit while sitting comfortably inside a 280-character cap,
  and the reader looked like it had failed to start. Units are now capped at
  about seven seconds of estimated speech, weighted for digits and split at
  line breaks first, since a table row is the unit a reader expects anyway.

### Storage says whether the voice data is healthy

- The same warning now appears on the **Storage** screen, above the three size
  rows, because Storage is where someone goes to work out why the app is
  misbehaving — and a fault outranks how much space a PDF is taking.
- It **checks rather than reports**: the reader's status strip shows what
  playback discovered, which depends on having pressed Play. Storage runs the
  check itself on appear, so the answer does not depend on what the user
  happened to do first. Off the main actor, since that check parses 2.6 MB —
  reading `PhonemeSupplement.shared` from a view body is exactly the hitch
  `prepare()` exists to avoid.
- The technical line is shown outright here rather than behind a tap, and is
  selectable: on the diagnostic screen that is the point, and it saves a step
  when someone is pasting it into a support email.
- No new strings — it reuses the reader's wording, so nothing needed
  translating.

### The reader is told when the voice data is broken

- The loaders report a bad load now, but only to the log — which helps whoever
  is reading the log, and not at all the person watching words disappear from a
  book. When the Studio voice data fails to load, the reader gets a banner:
  *"Some words may be missing."*
- **A status row, not an alert.** The app still reads; it just reads worse.
  Interrupting someone mid-book to say so would be its own bug. It is also not
  dismissible, because the condition does not resolve on its own and hiding it
  puts us back where we started — words vanishing with nothing saying why.
- It lives in the **voice status strip above the transport**, not under the
  title. The top slot is one that was explicitly objected to — five status rows
  used to stack there and shove the document down — and the strip is where voice
  status was deliberately consolidated: in reach in every mode, and already
  carrying an orange warning of exactly this shape for prepared audio running
  out. It takes first place in that strip's order, because "preparing…" and
  "ran out" both assume the voice data is fine and it isn't.
- The advice matches what the failure can actually distinguish: an unreadable
  resource can be transient, where reopening is enough, while a truncated one
  needs a reinstall. It now says to try reopening first rather than promising a
  reinstall fixes it.
- Tapping it reveals the technical line (`phoneme supplement '…' is not in the
  bundle`, or the lexicon's count mismatch), deliberately in English: it is what
  someone pastes into a support email.
- It reads state the warm-up already publishes rather than touching
  `PhonemeSupplement.shared` from a view body — that would drag the 2.6 MB parse
  onto the main thread, which is the thing `prepare()` exists to avoid.
- Localized into all eight languages, with "Studio Voices" left untranslated as
  everywhere else. Verified rendered on device in English and German — German
  being the longest string, and the one that would truncate if the layout were
  wrong.

### The dictionaries now fail loudly instead of degrading silently

- **A missing or truncated dictionary looked exactly like "that word isn't
  covered."** `PhonemeSupplement` fell back to an empty dictionary in silence,
  so a packaging mistake reached the reader as words vanishing from a book with
  nothing anywhere saying why — and every diagnosis of a vanishing word had to
  start by ruling this out by hand. It now records a `LoadFailure`
  (missing / unreadable / short), logs it at error level, and traps in debug
  builds. Deliberately **not** fatal in release: a reader mid-book is better
  served by degraded pronunciation than by a crash. The point is that it can no
  longer happen without leaving a trace.
- **The Misaki lexicon had no size floor at all.** It validated that every
  phoneme was inside Kokoro's vocabulary — which a truncated file passes
  happily, since the entries it *does* contain are fine — so a short load was
  accepted and words quietly fell through to fallback pronunciation. A load
  below 50k entries (the shipped ones carry 87k–110k) now throws
  `shortResource` naming the file, the count it got and the count it wanted.
- `prepare()` returns the failure rather than discarding it, and the app's
  warm-up path logs it. That path used to be `_ = try? engine.warmUp()`, which
  is precisely how a broken lexicon reached a user as speech with holes in it:
  the loader threw, nobody looked.
- Verified the alarm actually rings, not just that the happy path is quiet: with
  the floor temporarily raised above the real count, the suite fails with
  *"lexicon 'us_gold.json' parsed 90201 entries, expected at least 999999 — the
  resource is truncated"*.
- The supplement's own test suite used to `XCTSkipIf` when the resource was
  missing, which turned a packaging regression into a green run with a skip
  nobody reads. It now asserts the dictionary loaded.

### O'Brien and O'Connor were being dropped

- **A name the dictionary knows was still swallowed.** `NLTagger` hands some
  proper nouns back in pieces — "O'Brien" arrives as `O'B` + `rien` — so the
  unresolved set the engine builds is made of *fragments*. `annotate` then asked
  whether the whole word was in that set, which it never is, and returned the
  text untouched. The supplement holds `O'Brien → ObɹˈIɪn` the entire time and
  was simply never asked. Measured, not guessed: the first pass produced
  `[ ænd  əɹˈIvd]` — two empty slots where the names should be.
- Fixed by treating a word as unresolved when the unresolved fragments **tile it
  exactly**. Exact tiling rather than "contains a fragment", so a short fragment
  cannot annotate every longer word it happens to prefix. "O'Brien and O'Connor
  arrived" now says `ObɹˈIɪn ænd Okˈɑnəɹ əɹˈIvd`.
- **This also closed the L'Oréal gap**, which was pinned as a known limitation
  and blamed on the inline-override markup. It was never the markup: a word with
  both an apostrophe and an accent fragmented the same way and never reached the
  supplement either. Both tripwire tests were written to fail when their
  limitation was fixed, and both did; they are inverted now rather than deleted,
  exactly as their notes asked.
- One expectation was wrong rather than the code: `testSeparatorsStillSeparate`
  asserted that "U.S." produces `jˈuˌɛs` — the *welded* one-word form, the
  opposite of the separation the test is named for, and unobtainable anyway
  since the supplement's entry is `jˈuz` ("use"). It now requires both letters
  present and the welded form absent.

### Swift 6 language mode

- **The whole project moved to Swift 6** (`SWIFT_VERSION` 6.0 across all twelve
  build configurations). All four shipping targets and the test suite build with
  zero warnings in Debug *and* Release, and the unit suite still passes.
- The rule applied throughout was **`@MainActor` only where a type genuinely
  drives UI**, and locks or `nonisolated` where the code was already thread-safe
  by design. The ObservableObjects got the actor because that is what they
  already were in practice; the `AVSpeechSynthesizer`/`AVAudioPlayer` delegate
  callbacks got `nonisolated` because they arrive off-main, which is exactly
  what the `onMain` helpers existed to paper over.
- **The speech engine is deliberately not on the main actor.** Serialising
  renders there is what the jetsam fix just moved away from, so
  `KokoroSpeechEngine`, `StudioEngine.shared`, `ForegroundState` and
  `RenderAheadBuffer` stay off-actor and keep the locks they already had.
  `SpeechEngine` is still not `Sendable` — the claim would be forced onto eight
  conformers and `SystemSpeechEngine` leaves `cancelled` unguarded — so an
  `EngineBox` carries it across the three boundaries that need it, asserting the
  narrow truth at each site rather than a false one on the protocol.
- **Three real data races the compiler found, fixed rather than silenced.** The
  watch render captured the frame count and word markers as local `var`s mutated
  from two different AVFoundation callbacks (`RenderCapture` locks them). The
  share extension collected into arrays guarded by a serial queue the compiler
  could not see (`Collector<T>` makes the guarantee explicit). The audio export
  read `@Published` `turbo`/`playbackSpeed` and the voice list from the export
  queue — now snapshotted on the actor before the hop, which is what the code
  meant all along.
- Worth knowing what this is *not*: the previous "zero warnings" was measured
  under Swift 5 language mode, where most strict-concurrency diagnostics never
  ran at all. Turning the mode on is what surfaced the three races above.

### Studio Voices for Ari Helper

- **Ari Helper can borrow Studio Voices.** Ari narrates the films it generates,
  and did so with `AVSpeechSynthesizer` — instantly recognisable as a computer
  reading aloud, over footage somebody paid real money to generate. A
  subscriber should not hear the system voice just because the words are in a
  different app, and none of this engine should have to be built a second time.
  Ari leaves a request in the shared App Group container and opens
  `mispeaks://render?job=<id>`; `AriNarrationBridge` reads it, renders it, and
  writes the audio back beside the request. Ari never sees a weight, a voice
  file or a lexicon — only a finished clip.
- **The premium gate is checked on this side.** An app asking politely for a
  paid feature is still an app asking, so the entitlement is read here from the
  same store the export intent uses rather than trusted from the caller. A
  subscriber whose chosen voice is not downloaded yet gets the system renderer
  rather than an error — Ari's own fallback would be the same voice, and doing
  it here saves an app switch to be told no.
- The installed Studio voices are published to the shared container at launch,
  so Ari can offer them by name instead of guessing what this device has.

### The watch and the widget were never handed the catalog

- **Two bundles shipped zero `.lproj` directories.** `Localizable.xcstrings` was a
  member of exactly one target's Resources phase — the iOS app — and an app
  extension and an embedded watchOS app are each their own bundle. Nothing in
  either target passes an explicit `bundle:`, so every lookup fell through to the
  key: a German watch said *Play*, *Pause*, *Speed*, *Voice*, *No speeches yet*,
  and the German widget gallery said *Resume Reading*.
- **Nothing needed translating.** All 34 strings — 24 on the watch, 10 in the
  widget — were already in the catalog in all eight languages, because the iOS app
  uses the same wording. They were simply unreachable. The watch half landed in
  `b2a8088`; this adds the widget half, which that pass missed.
- Found by auditing the **built bundles** rather than the catalog, which is the only
  thing that shows it — the catalog was 100% complete the whole time and no
  `SWIFT_EMIT_LOC_STRINGS` harvest of the app target would ever have flagged it.
  Verified the same way: `Mi Speaks Widgets.appex` and `Mi Speaks Watch.app` now
  each carry de/es/fr/it/ja/ko/pt-BR/zh-Hans, and the keys resolve —
  *Resume Reading* → *Weiterlesen* / *読み上げを再開*, *Voice* → *Stimme* / *音声*.
- The Share extension is deliberately left out: its UI is a storyboard and it has
  zero localizable strings, which the same harvest confirms.

### Siri only understood English

- **The App Shortcut phrases were never localized.** The UI reached eight
  languages; the six spoken phrases behind the Play and Import shortcuts did
  not, because they land in an `AppShortcuts` stringsdata table of their own
  and the project had no `AppShortcuts.xcstrings` for it to compile — a German
  user had to say "Play Mi Speaks" for a shortcut sitting in a German
  Spotlight. Added the catalog and wrote all six phrases for de, es, fr, it,
  ja, ko, pt-BR and zh-Hans.
- Written as things people actually say, not translated English, because Siri
  matches the phrase literally: `${applicationName} abspielen`,
  `${applicationName}で読み上げを再開`, `用 ${applicationName} 开始朗读`.
  Korean sticks to the invariant particles (`에`/`에서`) so a Latin-script app
  name never lands on the wrong one. The verbs match the shortcut tiles the
  catalog already ships — fr *Lire*, ja *読み込む*, ko *가져오기*.
- Verified from the **built** product rather than the catalog: `xcstringstool`
  emits `AppShortcuts.strings` into all nine `.lproj`s and every key resolves
  with its `${applicationName}` token intact, and `appintentsnltrainingprocessor`
  now reports `Training …` for each of the nine locales and archives nine
  `nlu.appintents` models. Zero warnings from the AppIntents validators, which
  is the thing that would have failed App Store validation.

### Localization: 2.0 was about to ship in English

- **159 UI strings had never reached the string catalog.** It looked healthy —
  200 keys, nine languages, no gaps — and it was measuring the wrong thing. A
  `SWIFT_EMIT_LOC_STRINGS` harvest of the compiler's own keys found that every
  Studio Voices surface, the installer, the chapter list, the storage screen,
  the prepare row and the Help copy were absent from it entirely, so none of
  them had ever been offered for translation. Translated into all eight
  languages (160 × 8) and verified from the **built** product: each language's
  `Localizable.strings` in the app bundle resolves all 358 keys. "Studio
  Voices" is deliberately left untranslated everywhere — it is the product name
  someone will be hunting for in the app.
- Checked for the two crash shapes directly rather than trusting lint, which
  sorts specifiers and cannot see either: no argument-**order** swap on a key
  with mixed `%lld`/`%@` types, and nothing mixing bare and positional
  specifiers. The five translations that do reorder arguments all use `%1$`/`%2$`.
- **Store listing:** the Big 8 were still on 1.x copy and are now 2.0. One
  correction in all nine locales — PDF page view and chapter navigation were
  listed under PREMIUM and are not gated on Premium in the code. They are free,
  they should be, and the listing now says so.

### Say "read" correctly when it means the past tense

- The word the app says most often about itself was mispronounced. Misaki's
  gold lexicon carries both pronunciations keyed by part of speech — `DEFAULT`
  "ɹˈid" and `VBD`/`VBN` "ɹˈɛd" — but the Swift port infers a past tense from
  an "-ed" suffix, and "read" has none, so every lookup fell through to
  DEFAULT and the engine said "I have reed it".
- Only three gold entries need context (`read`, `reread`, `wound`; `used`
  already had its own rule). They are now retagged as participles when a
  perfect auxiliary or a passive be-form governs them. Punctuation arrives as
  its own token, so a sentence boundary naturally stops the search.
- Bare simple past — "she read the book yesterday" — is deliberately left
  alone: telling it from the present needs a tense-aware tagger, and guessing
  wrong would break the far more common present tense. `HeteronymTests` pins
  both the fix and the limitation.

### Fixed: two bugs the simulator exposed

- **The app launched to a blank white screen in the simulator.** A sample
  showed the main thread parked inside `AVSpeechSynthesisVoice(language:)` in
  `SpeakEasy.init`, on a dispatch semaphore that never signalled — the
  accessibility voices service had wedged. The default voice now resolves on a
  background queue.
- **The PDF page highlight painted the wrong words.** Measured against a real
  document, `PDFPage.characterBounds(at:)` does not agree with the
  `page.string` offsets the importer records: asked for the ten characters of
  "lighthouse" at the offset where `page.string` has exactly that word, it
  returned a rect 323 pt wide and two lines tall. `selection(for:)` indexes the
  same string and returns the word itself, and `selectionsByLine()` keeps a
  wrapped word from being painted as one slab. The highlight is also repainted
  on scroll now — it is drawn in view space, and the scroll it triggers to
  bring a word on screen used to slide the page out from under the paint it had
  just applied.

### Tooling: Studio Voices in the simulator, and no more blank screenshots

- `StudioVoiceStub` puts `AVSpeechSynthesizer` behind the `SpeechEngine` seam
  wearing the neural engine's constraints, so the render-ahead buffer, the clip
  player, the prepared-audio store and the word timings can be driven in the
  simulator exactly as they are on a device — MLX cannot create a Metal device
  there, and every Studio surface was gated on that. It cannot reach hardware
  (`#if targetEnvironment(simulator)`) and stands down under XCTest.
- `ScreenshotMode` gives the phone and iPad the scene flow the watch app
  already had, and draws a six-chapter demo book at launch so the chapter list
  in a capture is the real heading detection running on a real document.
- The capture rig silently produced four blank frames on a cold-booted
  simulator. It now waits for the app to actually paint (up to 90 s) and fails
  hard on a blank shot rather than framing and uploading it.

### Phase 5: prepare for offline, storage, and Help

- **Prepare for Offline.** `DocumentPreparer` renders a whole document up
  front into a durable `PreparedAudioStore`, with progress, cancellation and
  **resume** — interrupted at sentence 900 of 1000 it continues at 900 rather
  than starting over, and the manifest is saved every 10 sentences so a crash
  loses at most a few. `RenderAheadBuffer` checks prepared audio before
  rendering, and **a prepared document plays even when rendering is
  forbidden**, which is what makes a locked screen or a flight work rather
  than depending on how much happened to be buffered.
- Prepared audio is keyed by speech **and** voice **and** text content, so
  editing the text or changing voice re-renders instead of serving audio that
  no longer matches.
- **Storage screen** (Help → Storage) showing the three things that now
  occupy real space — the voice model, imported PDFs, prepared audio — each
  with a Clear action. Until now none of them were visible, let alone
  reclaimable.
- **Help** explains Studio Voices: what the download is, why a new document
  takes a moment to get going, why playback survives a screen lock, and that
  Prepare for Offline is the thing to use before a commute. The Free vs
  Premium line now leads with Studio Voices.

### Fixed

- **Prepared audio was ignored whenever rendering was forbidden** — exactly
  the case it exists for. `pump()` bailed on the foreground permission gate
  before reaching the prepared-clip check, so a prepared document still went
  silent on a locked screen. Prepared clips are now taken before the gate, in
  a loop rather than recursively, since a fully prepared document would
  otherwise recurse once per sentence in the look-ahead window.
- `clearPDFs` claimed in a comment to prune orphans while actually clearing
  everything, and carried a dead variable. The clearing is correct for a
  button labelled "Clear" — the footer already says the text survives and page
  view needs a re-import — so the comment was corrected to match, not the
  other way round.

### PDF page view and chapter navigation

- **`PDFStructure` + `PDFImporter`** keep what import used to throw away: a
  per-page character range for every page, and chapters. Chapters come from
  the document's own `outlineRoot`, with **font-size heading detection** as a
  fallback for the many books that have no outline — detected headings are
  labelled as such in the UI, because a guess should look like one.
- Detection works per **line** rather than per font run (a run covers
  everything in one font, so a running header and a chapter title in the same
  size arrive as one string), and rejects any title appearing on more than one
  page, since a running header repeats by definition.
- **`PDFPageReaderView`** shows the real page and paints the spoken word where
  it actually sits, via `PDFPage.characterBounds(at:)` unioned and converted
  into view space. The highlight is a `CAShapeLayer` sibling rather than a
  `PDFAnnotation` — an annotation mutates the document and redraws the page
  about thirty times a second. It follows the reader onto the next page and
  scrolls the word into view without fighting a user who is scrolling.
- **`PDFStore`** keeps the imported document, which page view requires and
  import previously discarded: the picked URL is security-scoped and stops
  being readable once import returns. Application Support, excluded from
  backup, with pruning for documents whose speech is gone.
- **`ChapterListView`** jumps the reader and the page view together, indenting
  nested outline entries so a real table of contents reads like one.
- **Pages are now separated by a blank line.** The old import concatenated
  page strings directly, running the last word of one page into the first word
  of the next — for the reader and for sentence splitting alike.
- Extraction reads `page.string` rather than `attributedString.string`,
  because those offsets are handed back to `characterBounds(at:)` and a
  mismatch would put the highlight on the wrong word.

### Studio Voices: fixes from first real use

Six problems, all reported from actually reading with it.

- **Ten-second silence before the first sentences.** Nothing warmed the engine,
  so the first render paid for a 310 MB weight load, a 12 MB lexicon parse, a
  2.6 MB dictionary parse AND the one-time ~4.8 s Metal shader compile, all
  while the user stared at a Play button that had visibly done nothing. Warm-up
  now happens when a Studio voice is **selected**, off the main thread, with a
  "Preparing the Studio voice…" line in the reader so the wait is explained.
  `stop()` also no longer unloads the weights, which made every subsequent
  Play pay the load again.
- **No word highlight.** The reader draws the highlight from the active
  sentence's own `currentWordRange`, not from `currentWordInSentence`, and the
  clip callback only set the latter. It now sets both, and advances
  `playbackPosition` per WORD like the live path, so the slider and the saved
  resume point move inside a sentence instead of jumping a whole one.
- **Playback stopped after one sentence in the background.** Two causes. The
  buffer was shallow because rendering was slow (above), and — the real bug —
  **nothing reconnected the buffer when the app returned to the foreground**,
  so rendering stopped on the first background trip and never restarted.
  `ForegroundState` changes now drive `engineAvailabilityChanged()`, the
  look-ahead window is 600 s rather than 120 s, and the foreground mirror is
  seeded from the real `applicationState` instead of assumed.
- **Voice packs downloaded one at a time.** They are ~510 KB each, 14 MB for
  all 28, against a 310 MB model — so the install now fetches every voice and
  the whole picker works when it finishes. The chosen voice is fetched first so
  playback can start while the rest arrive.
- **No way to preview a Studio voice.** `StudioVoicePreviewer` gives them the
  same spoken "Hi, I'm …" the system voices have.
- **"Get Better Voices" pointed at the worse option.** That button offers
  Apple's downloadable voices, so once Studio Voices are installed it is
  hidden — as is the Compact-voice banner in the reader.

### Studio Voices, phase 4: usable in the reader

- **`ClipPlayer`** plays a document as a sequence of pre-rendered clips and
  drives the same published state the live synthesizer path does, so the
  reader, widget feed and progress sync need no knowledge of which engine is
  speaking. Audio output is behind `ClipAudioOutput`, which makes the parts
  that actually break readers — advancing between sentences, pause/resume not
  restarting a clip, seeking clamping and clearing a stale highlight, speed
  changing playback without re-rendering — testable without playing anything.
- **`SpeakEasy` routes Studio voices to it**, in `speak(_:)` so the reader,
  App Intents and the command centre all route identically. Everything else
  falls through to the code that shipped. `stop()` unloads the 310 MB of
  weights rather than holding them while the user reads something else.
- **Studio Voices appear in the voice picker**, above the system voices, with
  the download offered inline and each voice pack fetched on demand. Gated on
  Premium.
- Speed applies to the **player**, pitch-corrected, never by re-rendering — a
  filled buffer cost real compute.
- `StudioVoiceSettings.isEnabled` defaults **off in Release** and on in DEBUG.

### Fixed

- **A render abandoned because the app was backgrounded was recorded as
  permanently failed.** Backgrounding once would have left those sentences
  unrenderable for the rest of the session — silent, and indistinguishable
  from "it just stops working after a while". Denials are now kept pending and
  retried on `engineAvailabilityChanged()`, while genuine failures are still
  remembered so a doomed sentence cannot spin.
- **Fixing that introduced an infinite recursion**: a still-pending sentence
  was re-pumped immediately, blowing the stack. A denial now waits for an
  availability signal instead of pumping.
- `ClipPlayer` was `@MainActor` while `SpeakEasy` is not, so nothing could
  call it. It is main-thread affine now, marshalling itself and running inline
  when already on main — deferring unconditionally added a frame of latency to
  every sentence boundary and made the sequencing untestable.
- A `stop()` that stopped nothing no longer announces a state change, which
  had the transport flicker before every play.

### Studio Voices, phase 3: installer + a way to hear it

- **`StudioVoiceInstaller`** downloads the ~310 MB model and the 510 KB voice
  packs, with honest progress, cancellation, and resume via `resumeData` so an
  interrupted download continues instead of starting over. The model plus one
  voice are fetched together, so a completed install can actually speak rather
  than finishing and then needing a second download nobody mentioned. A
  truncated file counts as absent, because a short safetensors fails deep
  inside MLX with something unhelpful.
- **`StudioVoiceLabView`** (DEBUG only, reachable from Help) plays a passage
  through the **shipping** pieces — `KokoroSpeechEngine` via
  `RenderAheadBuffer`, playback from the rendered files, the highlight replayed
  against the player clock — so it is an integration test you can listen to
  rather than a mock-up. It also lets any of the 28 voices be auditioned,
  downloading the pack on demand.
- The lab presents from Help **itself** rather than dismissing and asking
  `ContentView` to open it, which is the pattern that leaves SwiftUI on a blank
  window-locking sheet.
- Written with `URLSessionDownloadTask` rather than `URLSession.bytes`, which
  yields one byte at a time — iterating 310 million of those in Swift costs
  minutes of pure CPU. Caught before it shipped.

### Studio Voices, phase 2: the Kokoro engine (not yet reachable from the UI)

- **Kokoro-82M is vendored into the repo** as a local SPM package at
  `Packages/Kokoro` (Apache 2.0, see its `NOTICE` for provenance and the list
  of local modifications), depending on Apple's `mlx-swift` pinned exactly at
  0.31.3. Vendored rather than consumed remotely because upstream declares
  macOS only, because a shipping App Store build should not depend on a
  third-party repo staying reachable, and because the engine needs small local
  patches. The CoreML/ANE path is **removed** — it was ruled out on device and
  was the only source of compiler warnings in the vendored code.
- **`KokoroSpeechEngine`** implements `SpeechEngine`: `requiresPrerendering`
  is true, `canRenderNow` requires the app to be foreground-active AND the
  model installed, and the gate is re-checked immediately before every
  submission. Word timings come from the duration predictor, so the highlight
  is frame-accurate rather than estimated. Out-of-vocabulary words are filled
  in from `PhonemeSupplement`, consulted only for words Misaki itself failed
  on.
- **`ForegroundState`** mirrors `UIApplication.applicationState` from
  notifications, because the render queue has to consult it on every sentence
  and that API is main-thread only. `willResignActive` is the cutoff rather
  than `didEnterBackground`: backgrounding can follow immediately, and a
  render still in flight at that moment is what kills the process.
- **`StudioVoice`** is the catalog — the **28 English voices**, not all 54.
  The bundled G2P is English-only and there is no German or Korean voice at
  all, so the rest would produce silence. Blends ("af_heart,am_michael") are
  first-class and inherit their accent from the first component, since the
  accent decides which lexicon phonemizes the text.
- **`StudioVoiceStore`** puts the 310 MB download in Application Support
  rather than Caches — a download the user waited for must not be evicted
  under disk pressure — excluded from backup, with a partial download treated
  as absent.

### Fixed

- **MLX cannot initialise a Metal device in the iOS Simulator; it `abort()`s
  inside `mlx::core::metal::Device::Device()`.** The first cut set MLX's GPU
  cache limit in `KokoroSpeechEngine.init`, which reaches straight into MLX's
  Metal allocator — so merely *constructing* the engine crashed the whole unit
  suite, and would have taken the store-screenshot rigs with it, since those
  run on simulators. Every MLX entry point is now behind `isSupported`, the
  cache limit is applied when the model actually loads on a device, and a test
  asserts that constructing the engine touches no MLX at all.

### SpeechEngine seam + render-ahead buffer (shipped, not yet wired to playback)

- **`SpeechEngine`** — the seam between "what speaks" and "what the reader does
  with it". Engines produce `RenderedClip`s (a file, a duration and
  `SpokenWord` timings) rather than answering "speak this now", because a
  neural engine can only ever hand back audio it has already written down.
- **`requiresPrerendering`** is the load-bearing flag.
  `AVSpeechSynthesizer` says false — it is a system service and speaks fine
  from the background, so the reader still drives it live and nothing about
  today's playback changed. Any GPU-backed engine says true.
- **`SystemSpeechEngine`** implements the protocol over `AVSpeechSynthesizer`,
  capturing `willSpeakRangeOfSpeechString` markers during the write and
  converting them to audio offsets — the technique the watch app already uses.
  Voices that emit no markers fall back to character-weighted estimates, since
  a drifting highlight beats no highlight.
- **`RenderAheadBuffer`** keeps a look-ahead window of sentences rendered to
  disk, evicts behind the playhead (deleting the files, not just forgetting
  them), survives a failing sentence without wedging or retrying forever, and
  discards in-flight work when the document, voice or position changes.
- **It refuses to render whenever the engine says it may not**, and re-checks
  immediately before submitting. For a Metal engine that window is the
  difference between a render and a terminated process — submitting GPU work
  from the background does not fail politely.
- The scheduler is injectable, so the whole buffer is tested deterministically
  against a mock engine with no audio synthesized. 21 tests; suite is 405/405.

### Phoneme supplement (shipped, dormant until Studio Voices exist)

- **`PhonemeSupplement` + `Resources/phoneme-supplement.tsv`** — CMUdict
  (BSD-2-clause) converted into Kokoro's phoneme inventory. All 126,052 entries
  convert with zero out-of-vocabulary characters; the file is 2.6 MB and parses
  in ~0.1 s. Three lookup layers, in descending confidence: dictionary hit →
  inflection from a known stem (with the English voicing rules, so "Bennet" +
  plural is /s/ not /z/) → compound split, which is optional because it guesses.
- **Layer order is load-bearing.** Inflection must run before compound
  splitting or "Bennets" resolves as "ben" + "nets" and "pleasanter" as
  "plea" + "santer". A compound's second primary stress is demoted to
  secondary, since two primary stresses read as two words being announced.
- **It ships the whole dictionary, not just the 77k words Misaki lacks.** That
  saving was tried and reverted mid-change: the derivation layers look a word's
  PARTS up here, and those parts are ordinary words Misaki does know —
  "Netherfield" needs "nether" + "field" — so trimming them left the layers
  unable to resolve the cases they exist for.
- `annotate(_:unresolved:)` emits the `[word](/phonemes/)` override syntax
  Misaki's preprocessor understands. The caller passes the words **its own G2P
  failed on**; the supplement never decides what needs help, because a
  re-implemented known-word check over Misaki's raw JSON mishandles variant
  entries and over-annotates, measurably replacing the flapped-T `wˈATᵻd` for
  "waited" with a stiffer `wˈAtɪd`.
- Nothing calls this yet — the app still speaks only through
  `AVSpeechSynthesizer`. 19 tests; suite is 384/384.

### Kokoro spike — Studio Voices research

`docs/kokoro-spike/` holds the findings, the CMUdict→Kokoro converter, and a
reference word-timing implementation. Nothing under `docs/` is compiled.

Headlines: **RTF 0.081 on an M4 Pro (12.3× faster than real time)**, cold load
0.48 s, licensing clean (Apache-2.0 throughout, genuinely no espeak-ng), and
**exact word timings are achievable without forking** — `KModel.Output` already
carries the duration predictor's per-phoneme frame counts and Misaki already
returns per-word tokens; `KPipeline` just discards both.

The blocker found: Kokoro's bundled G2P has **no out-of-vocabulary fallback and
silently deletes unknown words** rather than mispronouncing them. Measured at
**2.03% of Pride and Prejudice** — `Darcy` 425×, `Bennet` 332×, `Bingley` 306×.
Adding CMUdict (BSD-2, 77k new entries, 0.5 MB gzipped) takes that to 0.437%,
and morphology plus compound splitting to 0.157%. Proven end to end through
Misaki's own `[word](/phonemes/)` override syntax with timings intact.

**Measured on an iPhone 17 Pro Max (iOS 27):** cold load **0.61 s**, RTF
**0.315** in a burst and **0.366** sustained over six minutes — 3.2× faster
than playback, thermal never past `fair`. Roughly 4× slower than an M4 Pro and
comfortably usable. The constraint is memory, not speed: MLX holds 310 MB
steady but **peaks at 1.4 GB per render**, and with the default buffer cache
the app was killed after a single sentence — `GPU.set(cacheLimit:)` plus
`clearCache()` after every render made 175+ consecutive renders run flat.
Battery is still unmeasured (the run that completed was on a charger).

**The CoreML/ANE escape hatch is closed.** Tested on device pinned to
`.cpuAndNeuralEngine`: first load takes **31.6 minutes** to compile for the
Neural Engine, it costs ~2 GB resident, it died on 3 of 3 attempts, and
decisively its **`maxPhonemeCount` is 62 against MLX's 510** — ten words per
forward, a fixed input shape that would put an audible seam every few seconds.
There is no background-capable neural engine on iPhone, so the prepare-ahead
buffer is the whole design rather than a fallback.

Also established: **GPU inference cannot run in the background on iPhone.**
Metal work from a backgrounded app is aborted
(`kIOGPUCommandBufferCallbackErrorBackgroundExecutionNotPermitted`), and iOS
26's background-GPU entitlement is iPad-M3-only. Rendering ahead to disk and
playing a file is therefore the architecture, not an optimisation — the same
shape the watch app already uses.

Still unmeasured: **on-device RTF and battery**. The stack does compile for
`arm64-apple-ios`; the measurement is the remaining go/no-go.

### Free tier, pricing and voice quality (unreleased)

The app had **no subscribers at all**. Two causes, both addressed here.

**1. The free tier proved nothing.** Free was capped at **255 characters** —
imports and pastes were truncated to 254 on the way in and the paywall fired
0.3s later. A PDF book arrived as two sentences. Nobody could evaluate the
app before being asked to pay for it.

- **The character cap is gone.** Free reads documents of any length: paste,
  PDF import, Vision OCR and the share extension all land in full.
- **Free gets a real library**: up to `FreeTier.savedSpeechLimit` (3) saved
  speeches, each with its own resume position, its widget snapshot and its
  launch restore. Premium is the *unlimited* library.
- Progress saving, the Resume Reading widget feed and launch restore are now
  gated on **library membership** rather than the entitlement — the correct
  condition, since free users have a library now. `update(id:speech:)` ADDS
  when the id is unknown, so every call site that could reach it is gated;
  calling it unconditionally would grow a free library without limit.
- The library sheet shows remaining free slots and presents the paywall
  **itself** rather than dismissing and asking `ContentView` to open it (see
  the sheet trap below).

**2. Premium sold nothing anybody wanted, and the voice — the only thing
users actually pay a TTS app for — was identical free and paid.**

- **Voice quality is finally visible.** `VoiceCatalog` now reads
  `AVSpeechSynthesisVoice.quality`, ranks pickers **Premium → Enhanced →
  Compact** within each language group, and badges every row. iOS preinstalls
  only Compact voices, so a fresh device made the app sound its worst while
  the picker presented that voice as equal to the best one. Language match
  still outranks quality — a Compact voice in the user's own language beats a
  foreign Premium one.
- **A "Mi Speaks can sound better" banner** appears while the device has
  nothing but Compact voices in the user's language, linking to a step-by-step
  guide to Apple's free Enhanced/Premium downloads. It disappears by itself
  the moment a better voice finishes installing, and it can be dismissed for
  good.
- **`PremiumView` rebuilt on `SubscriptionStoreView`.** The hand-rolled
  product list rendered a bare `displayName` + `displayPrice`, which meant the
  free trial was invisible, no plan was recommended, no per-month equivalent
  was shown, and none of the renewal disclosures Apple requires near a
  subscribe button were present. StoreKit's own view supplies all of it.
  Lifetime is a non-consumable so it cannot live inside that view — it gets
  its own `ProductView` underneath, deliberately kept as the "I don't want
  another subscription" option.

**App Store Connect (applied, live):**

- **7-day free trial** introductory offers created on Premium-Monthly and
  Premium-Yearly across **all 175 priced territories**. There were previously
  **no introductory offers of any kind** — no trial anywhere, while every
  competitor has one.
- **Subscription group levels were inverted** (Monthly level 1, Yearly level
  2). Level 1 is the *highest* service tier, so switching monthly → yearly was
  treated as a downgrade and deferred to renewal. Now Yearly 1, Monthly 2.
- The local `Mi Speaks.storekit` fixture gained the matching trials, and the
  shared scheme now references it so the paywall is testable in the simulator
  at all.

### Fixed

- **Blank white app on launch.** The first cut of the voice-quality nudge
  auto-presented the guide as a sheet from a timer inside `onAppear`, next to
  `ContentView`'s five other sheet modifiers — SwiftUI answered with a blank
  window-locking sheet and the whole app rendered white. Caught in the
  simulator, not by the unit suite. The nudge is an inline banner now, the
  voice picker **pushes** the guide inside its own navigation stack instead of
  dismissing and handing a second sheet to its parent, and
  `VoiceQualityUITests` guards the regression.

### Changed

- The speech editor's `UITextView` carries an `accessibilityIdentifier`
  (`SpeechEditor`) — a bare `UIViewRepresentable` text view is not otherwise
  addressable by UI tests or reachable by name for VoiceOver.

### Watch audio (build 32) — the real root cause, and a self-diagnosing status

- **Watch TTS now synthesizes each sentence to a file and plays it with
  `AVAudioPlayer` — the approach that actually drives the Apple Watch built-in
  speaker.** This finally targets the *real* root cause that doomed every prior
  build. On Apple Watch Series 4 and later, **live `AVSpeechSynthesizer.speak()`
  will not play through the built-in speaker** — only Bluetooth, or silence
  (documented limitation, confirmed on the Apple Developer Forums + Hacking with
  Swift). Build 31's live `speak()` was therefore doomed *regardless of session
  config*. Builds 29/30's `write(toBufferCallback:)` → `AVAudioEngine` path was
  silent from a buffer/connection format mismatch. The approach other watch apps
  use, now adopted here: render the utterance to a temp `.caf` with
  `AVSpeechSynthesizer.write(_:toBufferCallback:)` (the legitimate *file-saving*
  use of that API), then play the file with `AVAudioPlayer(contentsOf:)`.
  `AVAudioPlayer` reading a local file **does** route to the watch speaker. The
  `AVSpeechSynthesizer` is kept only for rendering-to-file and for the
  `willSpeakRangeOfSpeechString` markers.
- **The audio session is unchanged and still correct**: `.playback` / mode
  `.default` / route-sharing policy `.default` (NOT `.longFormAudio`, which is
  Bluetooth-only on watchOS), activated synchronously with `setActive(true)`
  before playback. `UIBackgroundModes=[audio]` in the watch `Info.plist` is
  retained.
- **Word highlight survives the switch.** The `willSpeakRange` markers fire
  during the file *render*; each is mapped to an audio time offset and replayed
  against `AVAudioPlayer.currentTime` by a display timer, publishing into the
  same `currentWordRange` the watch reader and the Resume Reading widget already
  consume — so the brand-pink read-along highlight is unchanged.
- **Self-diagnosing on-screen status (always on, Release too).** After each
  playback attempt the watch player shows a small monospaced status line with
  the **actual** runtime facts: the current output **route** (e.g. `Speaker` vs.
  a Bluetooth port name like `AirPods Pro`), whether the audio session activated,
  whether the file rendered (duration + bytes), and whether `AVAudioPlayer` is
  playing — plus any error. Route is shown first and tinted green for `Speaker`,
  so the user can read the real output route off the watch and report it. The
  same facts are also logged via `os.Logger` (subsystem
  `com.blaineam.Mi-Speaks.watch`, category `tts`).

### Fixed (build 30)
- **Resume Reading widget is now brand-pink in EVERY state.** The idle /
  paused (non-playing) widget faces were still rendering their accent
  furniture — the waveform glyph, progress ring/gauge, play button, and
  "Resume Reading" header — in system blue, because `.tint` / `.accentColor`
  resolve to the system accent inside a widget regardless of the target's
  global accent setting. Every idle-state accent now reads the shared
  `Color("AccentColor")` asset (the app's pink, sRGB 255,73,240) **by name**,
  matching the read-along face. The widget is pink whether playing or not.
  Verified by rendering the idle medium face (`/tmp/ms-widget-idle-medium.png`).
- **Widget read-along word highlight is a filled pink background, like the
  app and watch.** The current word is now drawn with a solid brand-pink
  background and white text (was a faint 40%-opacity wash that didn't read as
  a highlight), exactly matching the main app's reader and the watchOS app's
  word treatment. Verified by rendering the read-along face with a mid-word
  state (`/tmp/ms-widget-readalong-medium.png`). The honest WidgetKit cadence
  constraint is unchanged: per-word advance works in the foreground via
  budget-exempt timeline reloads; backgrounded playback degrades to
  sentence granularity.

### Watch audio (build 30)
- **Audited and hardened — the session recipe is unchanged.** Confirmed no
  code path in the watch target or shared files uses `.longFormAudio` or the
  async `activate(options:completionHandler:)`; the playback session stays
  `.playback` / `.default` mode / DEFAULT route-sharing policy with a
  synchronous `setActive(true)`, which is Apple's documented built-in-speaker
  recipe (Developer Forums thread 764292). watchOS provides **no** `.speaker`
  route override — an app cannot force the built-in speaker while AirPods /
  Bluetooth are connected; routing to connected AirPods is by design.
- Added an **output-format-mismatch guard** in the rendered-PCM engine path:
  if the hardware output bus settles on a different sample rate than the
  rendered buffers, the player→mixer connection is re-pinned so the engine
  resamples explicitly (prevents garbled / silent playback on device). Noted
  that `AVAudioEngine.isAutoShutdownEnabled` is macOS-only and unavailable on
  watchOS; the engine is instead kept warm by never stopping it between
  buffers or chained sentences.
- The playback **route is now logged in Release too** (`os.Logger`, subsystem
  `com.blaineam.Mi-Speaks.watch`, category `tts`), so the actual
  `currentRoute.outputs` is retrievable from Console / `log show` on **real
  hardware** — the decisive AirPods-OFF speaker test — not just the simulator.

### Fixed (build 29)
- **Watch speaker playback — root-caused and fixed.** Builds 26–28 all
  failed the same way: silent on the built-in speaker, audible only through
  connected AirPods. The session recipe build 28 landed (synchronous
  `setActive(true)`, `.playback`, DEFAULT route-sharing policy) was correct,
  but the *live* `AVSpeechSynthesizer.speak()` output path has never reliably
  reached the built-in speaker on Apple Watch — its real-time audio is
  effectively Bluetooth-or-nothing. Build 29 stops live-speaking on the
  watch entirely: each utterance is now **rendered to PCM** with
  `AVSpeechSynthesizer.write(_:toBufferCallback:)` and played as ordinary
  audio through an `AVAudioPlayerNode` on an `AVAudioEngine`, on the
  documented speaker session. Engine/player playback is the audio path that
  actually reaches the wrist speaker. Verified on the watch simulator: the
  live audio route during playback reports `Speaker (Speaker)`. (When AirPods
  are connected, watchOS routes to them by design — that is expected, not the
  bug; the bug was silence when they are *not* in use.) Word highlight is now
  driven by the synthesis word markers against the player node's playback
  clock, with a self-correcting byte-vs-frame offset interpretation and an
  even-spacing fallback for voices that emit no markers. A last-ditch live
  `speak()` fallback (on the synthesizer's own speaker-eligible session)
  covers any voice that refuses offline rendering.
- **Widget read-along now highlights the current word, in brand pink.** The
  medium/large Resume Reading read-along face now highlights the *word* being
  spoken (not just the sentence), and the highlight + accent furniture use
  the shared `AccentColor` asset (the app's pink) read **by name**, so the
  WidgetKit accent-environment / `.tint` leakage that was rendering the
  accent system-blue can no longer apply. Honest constraint: WidgetKit has no
  push rendering, so the highlight advances on throttled (~2.5/s) timeline
  reloads the app pushes while foreground — close to the spoken word on
  screen, degrading to sentence-granular when backgrounded.
- **Watch app icon** is now the white app glyph on the brand-pink gradient
  (was a blue glyph), matching the iOS icon.
- **Watch read-along highlight** uses the shared brand-pink `AccentColor`
  asset (verified pink on the watch simulator).

### Tests (build 29)
- `WatchPlayerModelTests` rewritten for the rendered-PCM playback path:
  asserts real playback uses the engine/player path (not live `speak()`),
  covers the word-marker → playback-time conversion (byte offsets *and* the
  frame-count self-correction), even-spacing fallback, and synchronous
  enqueue on `play()` (no activation window → the build-26 silent-play /
  dead-play-button classes are structurally impossible).
- `LastReadStoreTests`: `currentWordRange` round-trips through encode/decode
  and out-of-bounds / sentence-less ranges resolve to `nil` so a stale range
  can never reach (or crash) the widget render.

### Fixed (build 28)
- **Watch speaker playback, for real this time**: build 27's policy fix was
  not enough — the watch still refused to play through its built-in speaker
  because the player used watchOS's *asynchronous*
  `activate(options:completionHandler:)` session activation. That API is the
  long-form-audio flow: it always demands a Bluetooth route (presents the
  route picker, never the built-in speaker) regardless of the category's
  route-sharing policy. Playback now activates with plain synchronous
  `setActive(true)` on the `.playback` category with the DEFAULT
  route-sharing policy, which routes to the built-in speaker when no
  Bluetooth device is connected and to Bluetooth when one is. No code path
  sets `.longFormAudio` or calls the async activation anymore (pinned by
  unit tests).
- **Sentence double-enqueue guard**: stopping playback and replaying within
  the brief sentence-chaining hop could enqueue the next sentence twice
  (an utterance repeated). The deferred chain hop (and the instant
  voice-change restart) now carries an invalidation token that any stop
  bumps, so stale closures can never speak.

### Added (build 28)
- **Read-along widget**: while a speech is playing, the medium and large
  Resume Reading widget sizes flip to a read-along face showing the sentence
  currently being spoken (accent highlight bar, animated waveform, progress
  and title beneath) — like the main app's reader. Word-level highlight
  isn't possible in a timeline widget (WidgetKit has no sub-second refresh),
  so read-along is sentence-granular: the app reloads the widget timeline on
  sentence boundaries and whole-percent changes (those reloads are
  budget-exempt while the app is foreground or holds the active TTS audio
  session), and transport changes flip the face immediately. Stopping
  returns the widget to its resume face.
- **Large widget + styling pass**: added the `systemLarge` family and
  polished all faces — consistent uppercase section headers, clearer type
  hierarchy, tinted progress gauges, `widgetAccentable` marks for
  tinted/accented home screens, and a roomier large resume layout.

### Tests (build 28)
- New `ResumeReadingProviderTests` (7 tests): the widget timeline provider's
  entry carries the last-read speech's title + progress % from
  `LastReadStore` and a deep link that routes back to playback through
  `AppRouter` (store round-trip already covered by `LastReadStoreTests`).
  The provider's store read is injectable, so the suite is hermetic.

### Fixed (build 27)
- **Watch speaker playback**: the playback session now pins the DEFAULT
  route-sharing policy with the `.default` mode (the configuration watchOS
  documents for built-in-speaker output — `.longFormAudio` is
  Bluetooth-only), and the asynchronous session activation gained a
  watchdog: if activation hangs or fails, the player flips the synthesizer
  to its private auto-managed session and speaks best-effort instead of
  leaving a silently dead play button. Activation errors stay visible until
  audio actually starts.
- **Voice changes apply instantly** (iPhone + watch): picking a voice while
  reading restarts the current sentence in the new voice immediately.
  Previously the iPhone's sentence chaining kept reading with the old voice
  until a manual stop + replay ("voice change doesn't take"), and the watch
  waited for the next sentence. The Set Voice shortcut applies live too, and
  watch speed changes now restart the sentence at the new rate as well.
- **Personal Voice honesty**: voices that cannot actually speak on a device
  are never listed and never silently swapped. Personal Voice authorization
  is per device; the iPhone requests it before listing (as before) but now
  excludes personal voices unless the answer is *authorized*. watchOS
  reports Personal Voice as `unsupported` (the authorization API exists
  since watchOS 10, but the platform can't synthesize personal voices), so
  the watch picker excludes them and — if one was ever selected — playback
  falls back to the default voice with a visible "can't speak on this
  device" notice instead of silently substituting.

### Added (build 27)
- **Voice previews**: every voice row in the iPhone and watch pickers has a
  speaker button that speaks "Hi, I'm <name>." in that voice; starting a new
  preview stops the previous one. Previews use a private mixing/ducking
  audio session so they never disturb active playback.
- **Locale-filtered voice pickers**: both pickers list only the user's
  language voices (all regional variants, e.g. en-US/en-GB/en-AU) by
  default, with a persisted "Show All Languages" toggle that lists
  everything, local voices first with language captions.

### Internal (build 27)
- **VoiceCatalog**: shared, pure voice-list policy (locale filtering,
  Personal Voice gating, ordering) compiled into both apps and unit-tested
  on stubs; SpeakEasy, the watch picker, and watch voice resolution all go
  through it. The engine's voice list is now `@Published`, replacing the
  fixed-delay voice-name caching in front of the picker.
- **23 new hermetic unit tests** (330 total): audio-session policy spec,
  activation watchdog (timeout, failure fallback, once-only completion),
  instant voice/speed application, personal-voice fallback visibility,
  locale filtering, and preview behavior.

### Fixed (build 26)
- **Watch standalone library**: the iPhone now bulk-mirrors EVERY speech body
  into the watch's CloudKit mirror on launch and on library change — a
  one-shot whole-library migration plus incremental hash-diffed top-ups,
  batched (20 records/op) with per-record success tracking so offline
  failures retry on the next pass. Previously a body only mirrored when that
  speech was saved on the phone, so the watch couldn't cold-load older
  speeches without opening them on iPhone first.
- **Watch silent play**: the player only speaks AFTER the asynchronous
  watchOS audio-session activation completes (`.playback`/`.spokenAudio`,
  `usesApplicationAudioSession`), instead of racing it — fixing no-sound
  playback through the watch speaker when no Bluetooth route was connected.
  Activation failures and missing content now surface as a visible error
  state instead of silence.
- **Watch Smart Stack truthfulness**: playback publishes title, playing vs.
  paused rate, and progress to `MPNowPlayingInfoCenter` and answers remote
  commands (play/pause/toggle + next/previous sentence), so the system Now
  Playing tile reflects the real state.

### Changed (build 26)
- **Watch player redesign**: full-screen reader (current sentence prominent,
  neighbors dimmed, auto-scroll keeps it centered), digital-crown scrubbing
  through sentences with haptic detents (debounced resume at the landing
  sentence), skip back/forward sentence buttons and a centered bottom-bar
  transport, plus a playback-settings sheet for voice and speed (0.5×–2×,
  watch-local, applied from the next sentence).

### Internal
- **36 new hermetic unit tests** (307 total): cloud-mirror upsert planning
  (hash diffing, one-shot migration, batching), the scrub model (crown
  detents, skip, paused/idle edge cases), silent-play guard rails,
  voice/speed utterance mapping, and Now Playing state mapping.
- **Integer build numbers**: `CURRENT_PROJECT_VERSION` migrated from dotted
  `1.0.24` to integer `25` across all targets/configs (app, Share, Widgets,
  Watch, tests). First segment 25 > 1, so the new build sorts above every
  prior dotted build on the App Store Connect train.
- **Coverage ratchet**: `scripts/coverage-check.sh` runs the hermetic unit
  suite with code coverage and fails below `MIN_COVERAGE` (50% of app-logic
  lines — view bodies, share-extension UI, and generated code are explicitly
  excluded; see the script header). Wired into the local archive pipeline via
  `PREBUILD_CMD` in `.local-ci.conf`. Raise the ratchet as coverage grows;
  never lower it.
- **LastReadStore tests**: 5 hermetic round-trip/corruption tests for the
  app↔widget last-read bridge (was 0% covered).

### Added
- **Watch App Store screenshots**: the watch app gained a gated screenshot
  flow (`-MiSpeaksScreenshotScene player|list`, mirroring the phone's
  `-MiSpeaksScreenshotMode`) that loads a fictional demo library straight into
  the local text cache — no iCloud KVS, CloudKit, or progress-sync traffic,
  and the user's synced speeches are never shown. The player scene stages the
  reader animation mid-word (silently, via
  `WatchPlayerModel.primeForScreenshot`). `Tools/capture_screenshots.sh` gained
  a `watch` leg (Apple Watch Series 11 46mm simulator, native 416x496 — the
  ASC `APP_WATCH_SERIES_10` size, into `screenshots/watch-46mm/`), a device
  filter argument, and Mac-mute around capture windows only;
  `docs/appstore-screenshots/MiSpeaks-watch.monkr` (rose-gold Series 11 frame
  on the Coral Voice gradient) frames the set via the shared Monkr pipeline.

## [1.6.1]

### Changed
- **MillerKit 1.1.0** — real app version in About (not the package’s), suite privacy URL, shared support inbox, and tappable support rows that present correctly in Help.

## [1.6.2] — 2026-09-01

The watch-audio fix below ships, plus fully localized App Store screenshots
across the Big 8.

## 1.5.0 — 2026-06-11

### Added
- **Spotlight search**: saved speeches are indexed by their content (title +
  text, size-capped). Tap a result to jump straight back into the speech,
  ready to play. Indexing flows through an engine-level `shouldIndex` gate so
  future privacy rules have a single enforcement point.
- **Deep links**: new `mispeaks://speech/<uuid>?play=1` URL scheme.
- **App Intents** (Shortcuts/Siri, all chainable):
  - *Import Content* — text, plain-text/PDF file, or image (OCR) → saved speech
  - *Play / Pause / Resume Speech* — background-capable audio intents
  - *Set Voice* (by name, dynamic over installed voices) and *Set Playback Speed*
  - *Render Text to Audio* — text or saved speech + voice-by-name + rate →
    CAF audio file, fully offline
  - *Export Speech Section* — render a sentence range (numbering matches the
    reader) to an audio file
  - *Get/Set Setting* over a curated allowlist (premium status is read-only)
  - App Shortcuts for Play and Import
- **Resume Reading widget**: home screen small/medium + lock screen
  circular/rectangular/inline. Shows the last speech and progress, deep links
  back into playback, and donates Smart Stack relevance while a speech is
  partially read.
- **Apple Watch app** (watchOS 26): standalone, read-only player.
  - Speech list and playback progress sync via iCloud key-value storage;
    speech text mirrors through a CloudKit private database (with on-watch
    caching for offline reading).
  - On-watch speech synthesis with background audio (keeps reading
    wrist-down; speaker or Bluetooth).
  - Reader animation: the word being spoken is highlighted live.
  - Progress syncs both ways (speech id + character offset + timestamp,
    last-writer-wins) so iPhone and watch resume each other seamlessly.

### Changed
- Selected voice and playback speed now persist app-wide (previously
  per-window) so Shortcuts and the app stay in sync.
- Sentence parsing unified into a single shared parser used by the reader,
  the export intents, and the watch player.

### Fixed
- Audio export now produces a real AAC/MPEG-4 file matching its `.m4a`
  extension (it previously wrote raw PCM in a CAF container under a `.m4a`
  name, which some players refused) — and it's much smaller. All exports now
  go through the chunked pipeline, so short texts also wait for synthesis to
  finish before the share sheet appears and show the export progress UI.
  (The *Render Text to Audio* intent still intentionally outputs CAF.)
- Image-to-text import could hang when OCR found no text.

## 1.4.4

- Security patch release (crash vectors, Swift 6 concurrency warning).

## Earlier

- See git history.

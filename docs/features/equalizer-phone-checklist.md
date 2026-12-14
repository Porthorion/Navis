# Graph-first EQ: physical-phone checklist

Install the delivered **Navis Dev** APK. Its application ID is
`com.navis.app.navis.dev`; the standalone Navis installation should remain
separate. Installation and listening checks are deferred to the tester.

Use music you know, and save any existing work before testing discard or delete.

- **Graph editing:** select a handle, then drag immediately. Advanced changes
  frequency and gain; Simple/10-band changes gain only. The handle should not
  jump when grabbed, and a value bubble should stay visible above your finger.
  The selected band should be obvious (shaded curve, large numbered handle)
  in your usual theme. Q should move smoothly between Wider and Narrower. One
  drag should require one Undo; Redo should restore it.
- **Editor route:** from Equalizer tap Edit; the editor covers the whole window.
  Change a curve, then Close, Back and (desktop) Escape: each asks Discard
  Changes? with Keep Editing, Keep Draft and Discard. Keep Draft leaves a
  Resume Editing button on the view; Discard restores the sound from before.
  Without a curve change they close silently. Kill Navis Dev mid-edit and
  confirm Resume Editing returns. Output sits on the view; presets open from
  the card's selector (Choose a Preset).
- **Preset card:** the app-bar switch turns the EQ on and off (switch only);
  choosing a preset never flips it. The status reads On · Applied, On · Not
  applied or Off · …, with Unsaved Changes while a draft exists. Bass/Mids/
  Treble chips follow the curve and dim when off. A built-in shows Built In,
  its note and Edit a Copy; the editor eyebrow says Editing a copy of the name.
  Choose a Preset: Find in AutoEQ, Import, Save as New, tap applies and closes,
  the row menu reads Rename/Duplicate/Export/Delete (delete shows Undo). Check
  200% text, 320 dp width, desktop popover with Escape, and TalkBack.
- **Exact values:** tap Frequency, Gain, Q, and Preamp. Enter a precise value,
  then Done. Cancel and Back should restore the sound from before editing.
  Incomplete or invalid text should retain the last valid preview and prevent
  Done. Opening and accepting an untouched value should preserve its precision.
  The graph should remain visible while the keyboard is open.
- **Filters:** try all six Advanced types. Pass/notch filters should show gain
  as Not applicable. Add selects a neutral 1 kHz band; Delete removes only the
  selected band. Disabled bands remain hollow and disabled while edited.
  Overlapping bands should be reachable through the chooser or the band strip;
  after choosing one in the strip, dragging the stack should move that band.
- **Draft recovery:** edit two named presets and two modes, switch between them,
  leave the page, then restart Navis Dev. Each should resume its own work with
  `*`. Built-ins should offer Save as new; user presets should save in place.
  Discard should confirm removal across that preset's modes. Rename should
  retain work; deletion with drafts should offer explicit preservation/removal.
- **Advanced protection:** return to a fixed mode after editing Advanced, then
  choose Edit in Advanced. Resume should recover the earlier Advanced draft;
  Create a new preset should preserve both the original draft and the current
  curve under the new name.
- **AutoEQ:** import a parametric and a fixed-band preset. Confirm the original
  band count, mode, preamp, and source details. Edit, save, export, and reimport;
  untouched values and source attribution should remain intact. Fixed imports
  should keep their original frequencies and Q.
- **Output and listening:** compare enabled/bypassed playback. Change preamp and
  check the labeled Output response, attenuation, and effective output gain.
  The authored curve and band handles should remain independent of attenuation.
  Try seek, pause/resume, track changes, and background playback during edits.
- **Layouts and access:** test portrait/landscape (landscape should place the
  controls beside the graph), 200% text, light/dark themes, long preset names,
  and an open keyboard. All selected-band, Done/Cancel, and
  Undo/Redo/Save and the band panel (collapsed and expanded) should remain reachable. With TalkBack, verify band
  selection, labels/units, numeric entry, and increment/decrement actions.
- **Faders (Simple and 10 Bands):** drag each fader (one Undo entry per drag,
  the thumb follows the finger without jumping), − and + (0.5 dB), the Gain
  pencil, Band On, Edit in Advanced and the Preamp row. Rotate mid-drag, close
  mid-drag, kill the app mid-edit and use Resume Editing. With TalkBack, swipe
  up and down on a fader. Try 320 px wide and 200% text.
- **Real devices and performance:** try your headphones, Bluetooth connection,
  and speaker route; check interruptions and reconnects. Drag continuously in
  a 32-band preset and report any stutter, delayed sound changes, or mismatch
  between the visible draft and audio. Device-specific automatic preset
  switching is outside this revision.

For an issue, note the preset/mode, filter type, action, device/audio route,
whether playback was active, and whether a restart recovered the draft.

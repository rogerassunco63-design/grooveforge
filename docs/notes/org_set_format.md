# The `.Set` files of the ORG 2024 app

How `lib/services/style_import/org_set_reader.dart` reads them, worked out from
one file that a player exported. No file or sound of theirs belongs in this
repository. Little-endian, unencrypted.

- **Start**: `Music Studio Music`. At 0xc5 a count, then as many shared
  recordings: a number (from 0; instruments write it plus 1), a length in bytes,
  the sound.
- **Titles**: a 4-byte length, then the name, `\r1.2.9\r` (the app's version)
  and sometimes a bank and program. A nameless one opens each chapter.
- **Instruments**: a title, a table of 133 bytes whose last is the number of
  recordings, then those: 97 bytes each, followed by the sound unless it is
  shared. In the 97: root key (0), name (2), bits (35), channels (36), rate
  (37), shared number or 0 (41), frames (45), volume in percent (53), pan (57),
  loop when 2 (69), its start (73) and end (77). Another kind of instrument,
  with layers, is skipped.
- **Tracks**: a title, a table of 535 bytes, then events of 24 bytes. In the
  table: the id of the section (0), the instrument, counted from 0 (12), volume
  in percent (159), pan (163), number of events (531). An event: type (0, 2 is a
  note), key (8), velocity (12), start (16) and length (20), 500 to a beat
  of the tempo. Notes are written over C.
- **Styles**: the end of the file, a count then 72 bytes each: id (0), id of the
  style it belongs to (4), name (9), type (40), length (48), tempo (62). Types:
  0x110 intro, 0x120 variation, 0x130 fill, 0x140 break, 0x150 ending, plus the
  rank.

A recording plays from its root key up to the next one's; the file does not say
so, and the lowest also plays below. The fine tuning is not understood.

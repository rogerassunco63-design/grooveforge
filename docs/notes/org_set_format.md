# The `.Set` files of the ORG 2024 app

Notes for importing them, read from one file that a player exported. No file
or sound of theirs belongs in this repository.

- Little-endian, unencrypted. Starts with `Music Studio Music`; the version
  text (`1.2.9`) follows the name of each table.
- Names are a 4-byte length, then the text, a carriage return and the version.
- First come the sounds, as 16-bit samples, then the instruments, then the
  tracks (`Drum`, `Percussion`, `Bass`, `Acc. 1` to `Acc. 5`), then the styles.
- A track holds records of 24 bytes, among them notes (type 2: start, end,
  key, velocity) and pitch bends (type 0x35).
- The styles are at the end, in records of 72 bytes: `Intro`, `Variation`,
  `Fill`, `Break`, `Ending` and `Pad`, by a type of 0x110, 0x120, 0x130,
  0x140, 0x150 and 0x160 plus their rank, tied to the tracks by a number.

Not known yet: the unit of time, and how an instrument points to its sounds.

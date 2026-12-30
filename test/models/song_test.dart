// Tests for telling the singer from the song by a file's name.

import 'package:flutter_test/flutter_test.dart';

import 'package:grooveforge/models/song.dart';

void main() {
  test('the name of a file tells who sings what', () {
    for (final (title, artist, name) in [
      ('Banda Azul - Manhã', 'Banda Azul', 'Manhã'),
      ('Manhã - Ao Vivo - Banda Azul', 'Banda Azul', 'Manhã - Ao Vivo'),
      ('Banda Azul - Manhã - Ao Vivo', 'Banda Azul', 'Manhã - Ao Vivo'),
      ('Manhã - Ao Vivo', '', 'Manhã - Ao Vivo'),
      ('Manhã', '', 'Manhã'),
      ('Pré-refrão', '', 'Pré-refrão'),
    ]) {
      final song = Song(id: 'a', title: title, fileName: 'a.mp3');
      expect(song.credits, (artist: artist, name: name), reason: title);
    }
  });
}

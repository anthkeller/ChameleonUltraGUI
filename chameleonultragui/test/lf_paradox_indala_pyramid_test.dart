import 'dart:typed_data';

import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/general.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Paradox, Indala, and Farpointe Pyramid LF protocols', () {
    test('match firmware TagType IDs and LF frequency classification', () {
      expect(TagType.pyramid.value, 202);
      expect(TagType.paradox.value, 203);
      expect(TagType.indala.value, 300);

      expect(chameleonTagToFrequency(TagType.pyramid), TagFrequency.lf);
      expect(chameleonTagToFrequency(TagType.paradox), TagFrequency.lf);
      expect(chameleonTagToFrequency(TagType.indala), TagFrequency.lf);

      expect(numberToChameleonTag(202), TagType.pyramid);
      expect(numberToChameleonTag(203), TagType.paradox);
      expect(numberToChameleonTag(300), TagType.indala);
    });

    test('match firmware command IDs', () {
      expect(ChameleonCommand.scanPyramidTag.value, 3021);
      expect(ChameleonCommand.scanParadoxTag.value, 3022);
      expect(ChameleonCommand.writeParadoxToT5577.value, 3023);
      expect(ChameleonCommand.scanIndalaTag.value, 3026);
      expect(ChameleonCommand.writeIndalaToT5577.value, 3027);
      expect(ChameleonCommand.setParadoxEmulatorID.value, 5014);
      expect(ChameleonCommand.getParadoxEmulatorID.value, 5015);
      expect(ChameleonCommand.setIndalaEmulatorID.value, 5016);
      expect(ChameleonCommand.getIndalaEmulatorID.value, 5017);
      expect(ChameleonCommand.setPyramidEmulatorID.value, 5018);
      expect(ChameleonCommand.getPyramidEmulatorID.value, 5019);
    });

    test('match firmware UID byte lengths and card parsing', () {
      expect(uidSizeForLfTag(TagType.paradox), 6);
      expect(uidSizeForLfTag(TagType.indala), 8);
      expect(uidSizeForLfTag(TagType.pyramid), 16);

      final paradox = getLFCardFromUID(TagType.paradox, '0F 55 55 55 55 50');
      expect(paradox, isA<ParadoxCard>());
      expect(paradox.uid, Uint8List.fromList([0x0F, 0x55, 0x55, 0x55, 0x55, 0x50]));

      final indala =
          getLFCardFromUID(TagType.indala, 'A0 00 00 00 12 34 56 78');
      expect(indala, isA<IndalaCard>());
      expect(indala.uid.length, 8);

      final pyramid = getLFCardFromUID(
          TagType.pyramid, '00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F');
      expect(pyramid, isA<PyramidCard>());
      expect(pyramid.uid.length, 16);
    });
  });
}

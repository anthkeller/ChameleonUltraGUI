import 'dart:typed_data';

import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/general.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FDX-B (ISO 11784/11785) and AWID LF protocols', () {
    test('match firmware TagType IDs, LF classification, and command IDs', () {
      expect(TagType.fdxb.value, 110);
      expect(TagType.awid.value, 204);
      expect(TagType.desfire.value, 1300);

      expect(chameleonTagToFrequency(TagType.fdxb), TagFrequency.lf);
      expect(chameleonTagToFrequency(TagType.awid), TagFrequency.lf);
      expect(chameleonTagToFrequency(TagType.desfire), TagFrequency.hf);

      expect(uidSizeForLfTag(TagType.fdxb), 11);
      expect(uidSizeForLfTag(TagType.awid), 12);

      expect(ChameleonCommand.scanFdxBTag.value, 3024);
      expect(ChameleonCommand.writeFdxBToT5577.value, 3025);
      expect(ChameleonCommand.scanAwidTag.value, 3037);
      expect(ChameleonCommand.writeAwidToT5577.value, 3038);
      expect(ChameleonCommand.setFdxBEmulatorID.value, 5020);
      expect(ChameleonCommand.getFdxBEmulatorID.value, 5021);
      expect(ChameleonCommand.setAwidEmulatorID.value, 5022);
      expect(ChameleonCommand.getAwidEmulatorID.value, 5023);
      expect(ChameleonCommand.desfireGetVersion.value, 4047);
      expect(ChameleonCommand.desfireSetVersion.value, 4048);
      expect(ChameleonCommand.desfireClearData.value, 4049);
      expect(ChameleonCommand.desfireAddApp.value, 4050);
      expect(ChameleonCommand.desfireAddFile.value, 4051);
      expect(ChameleonCommand.desfireAppendFileData.value, 4052);
    });

    test('decodes FDX-B ISO 11784 country code, national ID, and animal flag',
        () {
      // Country code 999 (0x3E7), National ID 123456789012 (0x1CBE991A14), Animal flag = 1
      final card = FdxBCard.fromBytes(Uint8List.fromList([
        0x14, 0x1A, 0x99, 0xBE, 0xDC, 0xF9, 0x00, 0x80,
        0x00, 0x00, 0x00,
      ]));

      expect(card.countryCode, 999);
      expect(card.nationalId, 123456789012);
      expect(card.isAnimal, isTrue);
      expect(card.toViewableString(), startsWith('999-123456789012 '));
    });

    test('decodes AWID 26-bit format length, facility code, and card number',
        () {
      // Construct valid 96-bit AWID frame:
      // 8-bit preamble 0x01 + 22 x 4-bit (3 data bits + 1 odd parity bit)
      // Data bits (66 bits):
      //   bits 0..7   = 26 (0x1A = 00011010)
      //   bit  8      = even parity (0)
      //   bits 9..16  = FC 123 (01111011)
      //   bits 17..32 = CN 12345 (0011000000111001)
      //   bit  33     = odd parity (1)
      final dataBits = List<int>.filled(66, 0);
      void setVal(int start, int width, int val) {
        for (int i = 0; i < width; i++) {
          dataBits[start + i] = (val >> (width - 1 - i)) & 1;
        }
      }

      setVal(0, 8, 26);
      setVal(9, 8, 123);
      setVal(17, 16, 12345);
      dataBits[33] = 1;

      final frame = Uint8List(12);
      frame[0] = 0x01;
      for (int blk = 0; blk < 22; blk++) {
        final b0 = dataBits[blk * 3];
        final b1 = dataBits[blk * 3 + 1];
        final b2 = dataBits[blk * 3 + 2];
        final p = (b0 ^ b1 ^ b2) ^ 1; // odd parity
        final bits4 = [b0, b1, b2, p];
        for (int j = 0; j < 4; j++) {
          final pos = 8 + blk * 4 + j;
          if (bits4[j] != 0) {
            frame[pos ~/ 8] |= 1 << (7 - (pos % 8));
          }
        }
      }

      final card = AwidCard.fromBytes(frame);
      expect(card.bitLength, 26);
      expect(card.toViewableString(), startsWith('26-bit FC: 123, CN: 12345 '));
    });
  });
}

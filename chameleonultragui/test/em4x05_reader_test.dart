import 'package:chameleonultragui/gui/menu/tools/em4x05_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Em4x05ScanResult', () {
    test('decodes EM4305 Manchester RF/64 configuration word and 32-bit UID', () {
      // dataRate=0x3F (RF/64), encoding=0 (Manchester), LWR=0x0F, RL=0, WL=1 (bit 15)
      const res = Em4x05ScanResult(
        configWord: 0x00008F3F,
        uid: 0x12345678,
        uidHi: 0,
        isEm4x69: false,
        uidBlock: 15,
      );

      expect(res.chipName, 'EM4205 / EM4305');
      expect(res.uidHex, '12345678');
      expect(res.configHex, '0x00008F3F');
      expect(res.dataRateDivisor, 64);
      expect(res.encodingName, 'Manchester');
      expect(res.lastWordRead, 15);
      expect(res.readerTalkFirst, isFalse);
      expect(res.readLoginRequired, isFalse);
      expect(res.writeLoginRequired, isTrue);
    });

    test('decodes EM4x69 64-bit UID and Biphase RF/32 RTF flags', () {
      // dataRate=0x1F (RF/32), encoding=1 (Biphase, bit 6=1 -> 0x40), LWR=0x0E (0x0E00), RTF=1 (bit 13 -> 0x2000), RL=1 (bit 14 -> 0x4000)
      const res = Em4x05ScanResult(
        configWord: 0x00006E5F,
        uid: 0xAABBCCDD,
        uidHi: 0x01020304,
        isEm4x69: true,
        uidBlock: 13,
      );

      expect(res.chipName, 'EM4x69 (64-bit UID)');
      expect(res.uidHex, '01020304AABBCCDD');
      expect(res.dataRateDivisor, 32);
      expect(res.encodingName, 'Biphase');
      expect(res.lastWordRead, 14);
      expect(res.readerTalkFirst, isTrue);
      expect(res.readLoginRequired, isTrue);
      expect(res.writeLoginRequired, isFalse);
    });
  });
}

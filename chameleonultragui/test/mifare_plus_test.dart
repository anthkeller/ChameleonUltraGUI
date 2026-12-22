import 'dart:typed_data';

import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/desfire/desfire.dart';
import 'package:chameleonultragui/helpers/mifare_plus/mifare_plus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MifarePlusReader.classify', () {
    test('classifies MIFARE Plus X 4K SL3 from ATS historical bytes', () {
      final antiColl = CardData(
        uid: Uint8List.fromList([0x04, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66]),
        atqa: Uint8List.fromList([0x00, 0x42]),
        sak: 0x20,
        ats: Uint8List.fromList([
          0x75, 0x77, 0x81, 0x02,
          0xC1, 0x05, 0x2F, 0x2F, 0x00, 0x36, 0xC7,
        ]),
      );

      final info = MifarePlusReader.classify(antiColl, sl3AuthResponsive: true);
      expect(info.variant, 'MIFARE Plus X');
      expect(info.memorySize, '4 KB');
      expect(info.securityLevel, MifarePlusSecurityLevel.sl3);
      expect(info.supportsIsoDep, isTrue);
      expect(info.sl3AuthResponsive, isTrue);
    });

    test('classifies MIFARE Plus S 2K SL1 from SAK and ATQA', () {
      final antiColl = CardData(
        uid: Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD]),
        atqa: Uint8List.fromList([0x00, 0x04]),
        sak: 0x08,
        ats: Uint8List.fromList([0xC1, 0x05, 0x2F, 0x2F, 0x00, 0x35]),
      );

      final info = MifarePlusReader.classify(antiColl);
      expect(info.variant, 'MIFARE Plus S');
      expect(info.memorySize, '2 KB');
      expect(info.securityLevel, MifarePlusSecurityLevel.sl1);
      expect(info.supportsIsoDep, isFalse);
    });
  });

  group('MifarePlusReader.inspectCard', () {
    test('probes EV1 GetVersion and SL3 FirstAuthenticate then sends ResetAuth',
        () async {
      bool sawFirstAuth = false;
      bool sawResetAuth = false;
      int getVerStep = 0;

      Future<Uint8List> mockTransceive(
        Uint8List frame, {
        int respTimeoutMs = 500,
        bool activateRfField = true,
        bool waitResponse = true,
        bool appendCrc = true,
        bool autoSelect = true,
        bool keepRfField = false,
        bool checkResponseCrc = true,
      }) async {
        if (!waitResponse) return Uint8List(0);
        final blockNum = frame[0] & 0x01;
        // ISO7816-4 wrapped GetVersion (90 60 / 90 AF)
        if (frame.length >= 3 && frame[1] == 0x90) {
          final ins = frame[2];
          if (ins == 0x60) {
            getVerStep = 1;
            return Uint8List.fromList([
              0x02 | blockNum,
              0x04, 0x02, 0x01, 0x01, 0x00, 0x18, 0x05, // NXP MIFARE Plus EV1 4KB
              0x91, 0xAF,
            ]);
          }
          if (ins == 0xAF && getVerStep == 1) {
            getVerStep = 2;
            return Uint8List.fromList([
              0x02 | blockNum,
              0x04, 0x02, 0x01, 0x01, 0x00, 0x18, 0x05,
              0x91, 0xAF,
            ]);
          }
          if (ins == 0xAF && getVerStep == 2) {
            return Uint8List.fromList([
              0x02 | blockNum,
              0x04, 0x10, 0x20, 0x30, 0x40, 0x50, 0x60,
              0x11, 0x22, 0x33, 0x44, 0x55,
              0x10, 0x25,
              0x91, 0x00,
            ]);
          }
        }

        // Native SL3 FirstAuthenticate (0x70)
        if (frame.length >= 2 && frame[1] == 0x70) {
          sawFirstAuth = true;
          return Uint8List.fromList([
            0x02 | blockNum,
            0x90,
            ...List.filled(16, 0xAB),
          ]);
        }

        // Native SL3 ResetAuth (0x78)
        if (frame.length >= 2 && frame[1] == 0x78) {
          sawResetAuth = true;
          return Uint8List.fromList([0x02 | blockNum, 0x90]);
        }

        fail('Unexpected frame: $frame');
      }

      final session = IsoDepSession(mockTransceive);
      final reader = MifarePlusReader(session);
      final info = await reader.inspectCard(CardData(
        uid: Uint8List.fromList([0x04, 0x10, 0x20, 0x30, 0x40, 0x50, 0x60]),
        atqa: Uint8List.fromList([0x00, 0x42]),
        sak: 0x20,
        ats: Uint8List(0),
      ));

      expect(sawFirstAuth, isTrue);
      expect(sawResetAuth, isTrue);
      expect(info.variant, 'MIFARE Plus EV1');
      expect(info.memorySize, '4 KB');
      expect(info.securityLevel, MifarePlusSecurityLevel.sl3);
      expect(info.versionInfo, isNotNull);
    });

    test('TagType.mifarePlus and host command IDs match firmware', () {
      expect(TagType.mifarePlus.value, 1200);
      expect(ChameleonCommand.mfPlusGetConfig.value, 4053);
      expect(ChameleonCommand.mfPlusSetConfig.value, 4054);
      expect(ChameleonCommand.mfPlusSetKey.value, 4055);
      expect(ChameleonCommand.mfPlusSetBlocks.value, 4056);
      expect(ChameleonCommand.mfPlusGetBlocks.value, 4057);
    });
  });
}

import 'dart:typed_data';

import 'package:chameleonultragui/helpers/desfire/desfire.dart';
import 'package:chameleonultragui/helpers/general.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DesfireVersionInfo', () {
    test('parses MIFARE DESFire EV2 4KB GetVersion payload', () {
      final raw = Uint8List.fromList([
        // HW: NXP, DESFire, subtype 0, v18.0 (EV2), 4KB (0x18 => 1<<12 = 4096), ISO14443-4
        0x04, 0x01, 0x01, 0x12, 0x00, 0x18, 0x05,
        // SW: NXP, DESFire, subtype 0, v2.0, 4KB, ISO14443-4
        0x04, 0x01, 0x01, 0x02, 0x00, 0x18, 0x05,
        // 7-byte UID
        0x04, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66,
        // 5-byte batch
        0xAA, 0xBB, 0xCC, 0xDD, 0xEE,
        // Production week 24, year 2025 (BCD)
        0x24, 0x25,
      ]);

      final info = DesfireVersionInfo.fromBytes(raw);
      expect(info.vendorName, 'NXP Semiconductors');
      expect(info.productName, 'MIFARE DESFire EV2');
      expect(info.storageBytes, 4096);
      expect(info.storageDescription, '4 KB');
      expect(bytesToHexSpace(info.uid), '04 11 22 33 44 55 66');
      expect(info.productionWeek, 24);
      expect(info.productionYear, 2025);
    });
  });

  group('DesfireFileSettings', () {
    test('parses standard data file settings and free-read rights', () {
      final raw = Uint8List.fromList([
        0x00, // Standard data
        0x00, // Plain comm
        0xEE, // RW=Free (E), Change=Free (E)
        0xE0, // Read=Free (E), Write=Key 0
        0x00, 0x01, 0x00, // 256 bytes LE
      ]);
      final settings = DesfireFileSettings.fromBytes(0x02, raw);
      expect(settings.fileType, DesfireFileType.standardData);
      expect(settings.commMode, DesfireCommMode.plain);
      expect(settings.fileSize, 256);
      expect(settings.isFreeRead, isTrue);
      expect(settings.readKey, 0x0E);
      expect(settings.writeKey, 0x00);
    });

    test('parses value file settings', () {
      final raw = Uint8List.fromList([
        0x02, // Value file
        0x03, // Encrypted
        0x10, // RW=Key 1, Change=Key 0
        0x23, // Read=Key 2, Write=Key 3
        0x00, 0x00, 0x00, 0x00, // lower = 0
        0xE8, 0x03, 0x00, 0x00, // upper = 1000
        0x64, 0x00, 0x00, 0x00, // limited credit = 100
      ]);
      final settings = DesfireFileSettings.fromBytes(0x01, raw);
      expect(settings.fileType, DesfireFileType.valueFile);
      expect(settings.commMode, DesfireCommMode.encrypted);
      expect(settings.isFreeRead, isFalse);
      expect(settings.lowerLimit, 0);
      expect(settings.upperLimit, 1000);
      expect(settings.limitedCreditValue, 100);
    });
  });

  group('IsoDepSession & DesfireReader', () {
    test('handles PCB toggling, WTX, ISO-DEP chaining, and full DESFire scan',
        () async {
      final sentFrames = <Uint8List>[];
      int step = 0;

      // Scripted ISO-DEP PICC responses (PCB + ISO7816-4 DESFire response).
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
        sentFrames.add(Uint8List.fromList(frame));
        if (!waitResponse) return Uint8List(0);

        final pcb = frame[0];
        // S(WTX) echo reply handling
        if (pcb == 0xF2) {
          return Uint8List.fromList([
            0x02, // I-block 0
            0x04, 0x01, 0x01, 0x01, 0x00, 0x16, 0x05, // EV1 2KB HW
            0x91, 0xAF,
          ]);
        }

        // R(ACK) for chained response
        if ((pcb & 0xF0) == 0xA0) {
          return Uint8List.fromList([
            0x02, // Final I-block (block 0)
            0x04, 0x05, 0x06, 0x91, 0x00,
          ]);
        }

        final blockNum = pcb & 0x01;
        final ins = frame[2]; // 90 <ins> 00 00 ...
        step++;

        // 1. GetVersion frame 1 -> trigger WTX first
        if (ins == 0x60 && step == 1) {
          return Uint8List.fromList([0xF2, 0x01]);
        }
        // 2. GetVersion frame 2 (SW)
        if (ins == 0xAF && step == 2) {
          return Uint8List.fromList([
            0x02 | blockNum,
            0x04, 0x01, 0x01, 0x01, 0x04, 0x16, 0x05,
            0x91, 0xAF,
          ]);
        }
        // 3. GetVersion frame 3 (UID + batch + prod date)
        if (ins == 0xAF && step == 3) {
          return Uint8List.fromList([
            0x02 | blockNum,
            0x04, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF,
            0x01, 0x02, 0x03, 0x04, 0x05,
            0x12, 0x24,
            0x91, 0x00,
          ]);
        }
        // 4. Select PICC master (000000) or App (F50100)
        if (ins == 0x5A) {
          return Uint8List.fromList([0x02 | blockNum, 0x91, 0x00]);
        }
        // 5. GetFreeMemory
        if (ins == 0x6E) {
          return Uint8List.fromList(
              [0x02 | blockNum, 0x00, 0x04, 0x00, 0x91, 0x00]); // 1024 B
        }
        // 6. GetKeySettings
        if (ins == 0x45) {
          return Uint8List.fromList(
              [0x02 | blockNum, 0x0F, 0x81, 0x91, 0x00]); // AES, 1 key
        }
        // 7. GetApplicationIDs
        if (ins == 0x6A) {
          return Uint8List.fromList(
              [0x02 | blockNum, 0xF5, 0x01, 0x00, 0x91, 0x00]);
        }
        // 8. GetFileIDs
        if (ins == 0x6F) {
          return Uint8List.fromList([0x02 | blockNum, 0x02, 0x91, 0x00]);
        }
        // 9. GetFileSettings
        if (ins == 0xF5) {
          return Uint8List.fromList([
            0x02 | blockNum,
            0x00, 0x00, 0xEE, 0xEE, 0x06, 0x00, 0x00,
            0x91, 0x00,
          ]);
        }
        // 10. ReadData -> return ISO-DEP chained I-block (PCB 0x12 | blockNum)
        if (ins == 0xBD) {
          return Uint8List.fromList([
            0x12 | blockNum, // Chaining bit set
            0x01, 0x02, 0x03,
          ]);
        }

        fail('Unexpected INS 0x${ins.toRadixString(16)} at step $step');
      }

      final session = IsoDepSession(mockTransceive);
      final reader = DesfireReader(session);
      final dump = await reader.scanCard();

      expect(dump.version.productName, 'MIFARE DESFire EV1');
      expect(dump.version.storageDescription, '2 KB');
      expect(dump.freeMemory, 1024);
      expect(dump.masterKeySettings?.keyType, DesfireKeyType.aes);
      expect(dump.applications.length, 1);
      expect(dump.applications.first.aidHex, 'F50100');
      expect(dump.applications.first.files.length, 1);
      expect(
        bytesToHexSpace(dump.applications.first.files.first.data!),
        '01 02 03 04 05 06',
      );
      // Verify session closed RF field with empty frame at end.
      expect(sentFrames.last, isEmpty);
    });
  });
}

import 'dart:typed_data';

import 'package:chameleonultragui/gui/menu/tools/tcl_emv_tool.dart';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/desfire/desfire.dart';
import 'package:chameleonultragui/helpers/general.dart';
import 'package:chameleonultragui/helpers/ndef.dart';
import 'package:chameleonultragui/helpers/type4/type4_ndef.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Wave 4 protocol IDs & tag types', () {
    test('TagType values match firmware tag_base_type.h', () {
      expect(TagType.st25ta.value, 2000);
      expect(TagType.seos.value, 3001);
      expect(getTagTypeByValue(2000), TagType.st25ta);
      expect(getTagTypeByValue(3001), TagType.seos);
      expect(chameleonTagToFrequency(TagType.st25ta), TagFrequency.hf);
      expect(chameleonTagToFrequency(TagType.seos), TagFrequency.hf);
    });

    test('ChameleonCommand values match firmware data_cmd.h', () {
      expect(ChameleonCommand.bleGetAdvertisingEnable.value, 1044);
      expect(ChameleonCommand.bleSetAdvertisingEnable.value, 1045);
      expect(ChameleonCommand.seosReadEmuData.value, 4042);
      expect(ChameleonCommand.seosWriteEmuData.value, 4043);
      expect(ChameleonCommand.seosWriteEmuKeys.value, 4044);
      expect(ChameleonCommand.mf1GetStrictKeyBAuth.value, 4045);
      expect(ChameleonCommand.mf1SetStrictKeyBAuth.value, 4046);
      expect(ChameleonCommand.st25taGetNdef.value, 4058);
      expect(ChameleonCommand.st25taSetNdef.value, 4059);
    });
  });

  group('DESFire lossless persistence JSON', () {
    test('round-trips version, apps, standard files, and value files', () {
      final rawVersion = Uint8List.fromList([
        // HW (7 bytes): NXP DESFire EV2 4KB
        0x04, 0x01, 0x01, 0x12, 0x00, 0x18, 0x05,
        // SW (7 bytes)
        0x04, 0x01, 0x01, 0x02, 0x00, 0x18, 0x05,
        // UID (7 bytes) + Batch (5 bytes) + Prod week/year (2 bytes)
        0x04, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66,
        0xAA, 0xBB, 0xCC, 0xDD, 0xEE,
        0x25, 0x26,
      ]);
      final original = DesfireCardDump(
        version: DesfireVersionInfo.fromBytes(rawVersion),
        freeMemory: 3200,
        masterKeySettings: const DesfireKeySettings(
          settingsByte: 0x0F,
          maxKeyCountByte: 0x81,
        ),
        applications: [
          DesfireApplicationDump(
            aid: Uint8List.fromList([0x01, 0x02, 0x03]),
            keySettings: const DesfireKeySettings(
              settingsByte: 0x0B,
              maxKeyCountByte: 0x84,
            ),
            files: [
              DesfireFileDump(
                fileId: 0x01,
                settings: const DesfireFileSettings(
                  fileId: 0x01,
                  rawFileType: 0x00,
                  rawCommMode: 0x00,
                  accessRightsLow: 0xEE,
                  accessRightsHigh: 0xEE,
                  fileSize: 4,
                ),
                data: Uint8List.fromList([0xDE, 0xAD, 0xBE, 0xEF]),
              ),
              const DesfireFileDump(
                fileId: 0x02,
                settings: DesfireFileSettings(
                  fileId: 0x02,
                  rawFileType: 0x02,
                  rawCommMode: 0x00,
                  accessRightsLow: 0xE0,
                  accessRightsHigh: 0x00,
                ),
                value: 12345,
              ),
            ],
          ),
        ],
      );

      final json = original.toPersistenceJson();
      final restored = DesfireCardDump.tryFromPersistenceJson(json);
      expect(restored, isNotNull);
      expect(restored!.version.toRawBytes(), rawVersion);
      expect(restored.freeMemory, 3200);
      expect(restored.masterKeySettings!.settingsByte, 0x0F);
      expect(restored.masterKeySettings!.maxKeyCountByte, 0x81);
      expect(restored.applications.length, 1);
      expect(restored.applications[0].aid, Uint8List.fromList([0x01, 0x02, 0x03]));
      expect(restored.applications[0].files.length, 2);
      expect(
        restored.applications[0].files[0].data,
        Uint8List.fromList([0xDE, 0xAD, 0xBE, 0xEF]),
      );
      expect(restored.applications[0].files[1].value, 12345);
    });

    test('returns null for unrecognized format', () {
      expect(
        DesfireCardDump.tryFromPersistenceJson({'format': 'other'}),
        isNull,
      );
    });
  });

  group('Type 4 NDEF & NTAG 424 DNA SDM/SUN', () {
    test('detects encrypted PICCData, SDMMAC, UID, and counter parameters', () {
      const url =
          'https://verify.example.com/tap?picc_data=0123456789ABCDEF0123456789ABCDEF&cmac=A1B2C3D4E5F60718&ctr=00002A&uid=04112233445566';
      final inspection = SdmUrlInspection.inspectUri(url);
      expect(inspection, isNotNull);
      expect(inspection!.hasSdmParameters, isTrue);
      expect(inspection.detectedParams.keys,
          contains('PICCData (picc_data)'));
      expect(inspection.detectedParams.keys, contains('SDMMAC (cmac)'));
      expect(inspection.detectedParams.keys, contains('UID Mirror (uid)'));
      expect(inspection.detectedParams['Read Counter (ctr)'],
          contains('(42)'));
    });

    test('returns null for ordinary URLs without SDM parameters', () {
      expect(
        SdmUrlInspection.inspectUri('https://chameleonultra.com/?foo=bar'),
        isNull,
      );
    });

    test('encodes and decodes URI and Text NDEF messages including long payloads',
        () {
      final uriMsg = buildUriNdefMessage('https://github.com/RfidResearchGroup');
      final uriRecs = NdefCodec.decodeMessage(uriMsg);
      expect(uriRecs.length, 1);
      expect(uriRecs[0].kind, NdefRecordKind.uri);
      expect(uriRecs[0].displayValue, 'https://github.com/RfidResearchGroup');

      final longText = List.filled(400, 'A').join();
      final textMsg = buildTextNdefMessage(longText);
      final textRecs = NdefCodec.decodeMessage(textMsg);
      expect(textRecs.length, 1);
      expect(textRecs[0].kind, NdefRecordKind.text);
      expect(textRecs[0].displayValue, longText);
    });

    test('classifies NTAG 424 DNA and ST25TA chips', () {
      final ntag424Raw = Uint8List.fromList([
        0x04, 0x04, 0x02, 0x30, 0x00, 0x11, 0x05,
        0x04, 0x04, 0x02, 0x01, 0x02, 0x11, 0x05,
        0x04, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF,
        0x01, 0x02, 0x03, 0x04, 0x05, 0x10, 0x25,
      ]);
      final v = DesfireVersionInfo.fromBytes(ntag424Raw);
      expect(
        Type4NdefReader.classifyChip(v, v.uid),
        'NTAG 424 DNA',
      );
      expect(
        Type4NdefReader.classifyChip(
            null, Uint8List.fromList([0x02, 0xE2, 0x00, 0x11, 0x22, 0x33, 0x44])),
        'STMicroelectronics ST25TA / M24SR',
      );
    });
  });

  group('EMV summary parser', () {
    test('extracts hex and printable ASCII runs', () {
      final payload = Uint8List.fromList([
        0x6F, 0x14, 0x84, 0x0E,
        ...'2PAY.SYS.DDF01'.codeUnits,
        0x90, 0x00,
      ]);
      final lines = parseEmvSummaryLines(payload);
      expect(lines.length, 2);
      expect(lines[0], contains('Raw (20 bytes)'));
      expect(lines[1], contains('2PAY.SYS.DDF01'));
    });
  });
}

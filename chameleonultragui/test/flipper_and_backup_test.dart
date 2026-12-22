import 'dart:typed_data';

import 'package:chameleonultragui/helpers/card_save_converters.dart';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/slot_backup.dart';
import 'package:chameleonultragui/sharedprefsprovider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Flipper Zero .rfid import & export', () {
    final samples = <(String, TagType, String)>[
      ('EM4100', TagType.em410X64, 'DE AD BE EF 88'),
      ('FDX-B', TagType.fdxb, '01 02 03 04 05 06 07 08 09 0A 0B'),
      ('AWID', TagType.awid, '01 1A 02 03 04 05 06 07 08 09 0A 0B'),
      ('Indala26', TagType.indala, 'A0 00 00 00 12 34 56 78'),
      ('Pyramid', TagType.pyramid, '00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F'),
      ('Paradox', TagType.paradox, '0F 55 55 56 95 A9'),
      ('SecuraKey', TagType.securakey, '01 02 03 04 05 06 07 08 09 0A 0B 0C'),
      ('Gallagher', TagType.gallagher, '01 02 03 04 05 06 07 08 09 0A 0B 0C'),
      ('Presco', TagType.presco, '00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F'),
      ('Visa2000', TagType.visa2000, '01 02 03 04 05 06 07 08 09 0A 0B 0C'),
      ('Noralsy', TagType.noralsy, '01 02 03 04 05 06 07 08 09 0A 0B 0C'),
      ('Keri', TagType.keri, 'E0 00 00 01 02 03 04 05'),
      ('Nexwatch', TagType.nexwatch, '56 00 00 01 02 03 04 05 06 07 08 09'),
      ('Viking', TagType.viking, '11 22 33 44'),
      ('Jablotron', TagType.jablotron, '01 02 03 04 05'),
      ('PAC/Stanley', TagType.pac, '31 32 33 34 35 36 37 38'),
      ('IDTECK', TagType.idteck, '49 44 54 45 43 4B 01 02'),
    ];

    for (final (keyType, tagType, hexData) in samples) {
      test('round-trips $keyType ($tagType)', () {
        final rfid = 'Filetype: Flipper RFID key\n'
            'Version: 1\n'
            'Key type: $keyType\n'
            'Data: $hexData\n';
        final imported = flipperRfidToCardSave(rfid);
        expect(imported.tag, tagType);
        expect(imported.uid, hexData);

        final exported = cardSaveToFlipperRfid(imported);
        expect(exported, isNotNull);
        expect(exported, contains('Key type: $keyType'));
        expect(exported, contains('Data: $hexData'));
      });
    }
  });

  group('Flipper Zero .nfc import & export', () {
    test('imports header-only MIFARE DESFire .nfc without crashing', () {
      const nfc = '''
Filetype: Flipper NFC device
Version: 4
Device type: Mifare DESFire
UID: 04 11 22 33 44 55 66
ATQA: 44 03
SAK: 20
ATS: 06 75 77 81 02 80
''';
      final card = flipperNfcToCardSave(nfc);
      expect(card.tag, TagType.desfire);
      expect(card.uid, '04 11 22 33 44 55 66');
      expect(card.atqa, Uint8List.fromList([0x44, 0x03]));
      expect(card.sak, 0x20);
      expect(card.ats, Uint8List.fromList([0x06, 0x75, 0x77, 0x81, 0x02, 0x80]));

      final exported = cardSaveToFlipperNfc(card);
      expect(exported, contains('Device type: Mifare DESFire'));
      expect(exported, contains('ATQA: 44 03'));
      expect(exported, contains('SAK: 20'));
      expect(exported, contains('ATS: 06 75 77 81 02 80'));
    });

    test('imports and exports NTAG 213 Page lines', () {
      final pages = List.generate(
          45, (i) => 'Page $i: 00 01 02 ${i.toRadixString(16).padLeft(2, '0').toUpperCase()}');
      final nfc = '''
Filetype: Flipper NFC device
Version: 4
Device type: NTAG/Ultralight
UID: 04 AA BB CC DD EE FF
ATQA: 00 44
SAK: 00
NTAG/Ultralight type: NTAG213
${pages.join('\n')}
''';
      final card = flipperNfcToCardSave(nfc);
      expect(card.tag, TagType.ntag213);
      expect(card.data.length, 45);
      expect(card.data[44], Uint8List.fromList([0x00, 0x01, 0x02, 44]));

      final exported = cardSaveToFlipperNfc(card);
      expect(exported, contains('Pages total: 45'));
      expect(exported, contains('Page 44: 00 01 02 2C'));
    });
  });

  group('DeviceSlotBackup serialization', () {
    test('round-trips 8-slot backup JSON cleanly', () {
      final backup = DeviceSlotBackup(
        activeSlot: 3,
        exportedAt: '2026-12-22T21:30:00Z',
        slots: [
          SlotBackupEntry(
            slot: 0,
            hfEnabled: true,
            lfEnabled: true,
            hfCard: CardSave(
              uid: '04 11 22 33 44 55 66',
              name: 'Office ST25TA',
              tag: TagType.st25ta,
              sak: 0x20,
              atqa: Uint8List.fromList([0x44, 0x00]),
              data: [Uint8List.fromList([0xD1, 0x01, 0x05, 0x55, 0x04, 0x61, 0x2E, 0x63])],
            ),
            lfCard: CardSave(
              uid: 'DE AD BE EF 88',
              name: 'Garage EM',
              tag: TagType.em410X,
            ),
          ),
          const SlotBackupEntry(
            slot: 1,
            hfEnabled: false,
            lfEnabled: false,
          ),
        ],
      );

      final encoded = backup.toJsonString();
      final decoded = DeviceSlotBackup.fromJsonString(encoded);
      expect(decoded.activeSlot, 3);
      expect(decoded.slots.length, 2);
      expect(decoded.slots[0].hfEnabled, isTrue);
      expect(decoded.slots[0].hfCard!.tag, TagType.st25ta);
      expect(decoded.slots[0].hfCard!.data.first.length, 8);
      expect(decoded.slots[0].lfCard!.tag, TagType.em410X);
      expect(decoded.slots[1].hfCard, isNull);
    });

    test('rejects invalid backup format', () {
      expect(
        () => DeviceSlotBackup.fromJsonString('{"format":"unknown"}'),
        throwsFormatException,
      );
    });
  });
}

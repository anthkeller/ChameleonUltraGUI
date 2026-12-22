import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/general.dart';

void main() {
  group('ASK & PSK LF protocols (SecuraKey, Gallagher, Presco, Visa2000, Noralsy, Keri, NexWatch)', () {
    test('TagType values and UID sizes match firmware protocol definitions', () {
      expect(TagType.securakey.value, 120);
      expect(TagType.gallagher.value, 130);
      expect(TagType.presco.value, 155);
      expect(TagType.visa2000.value, 160);
      expect(TagType.noralsy.value, 175);
      expect(TagType.keri.value, 305);
      expect(TagType.nexwatch.value, 308);

      expect(uidSizeForLfTag(TagType.securakey), 12);
      expect(uidSizeForLfTag(TagType.gallagher), 12);
      expect(uidSizeForLfTag(TagType.presco), 16);
      expect(uidSizeForLfTag(TagType.visa2000), 12);
      expect(uidSizeForLfTag(TagType.noralsy), 12);
      expect(uidSizeForLfTag(TagType.keri), 8);
      expect(uidSizeForLfTag(TagType.nexwatch), 12);
    });

    test('Command IDs match firmware data_cmd.h', () {
      expect(ChameleonCommand.scanSecuraKeyTag.value, 3039);
      expect(ChameleonCommand.writeSecuraKeyToT5577.value, 3040);
      expect(ChameleonCommand.scanGallagherTag.value, 3041);
      expect(ChameleonCommand.writeGallagherToT5577.value, 3042);
      expect(ChameleonCommand.scanPrescoTag.value, 3043);
      expect(ChameleonCommand.writePrescoToT5577.value, 3044);
      expect(ChameleonCommand.scanVisa2000Tag.value, 3045);
      expect(ChameleonCommand.writeVisa2000ToT5577.value, 3046);
      expect(ChameleonCommand.scanNoralsyTag.value, 3047);
      expect(ChameleonCommand.writeNoralsyToT5577.value, 3048);
      expect(ChameleonCommand.scanKeriTag.value, 3049);
      expect(ChameleonCommand.writeKeriToT5577.value, 3050);
      expect(ChameleonCommand.scanNexWatchTag.value, 3051);
      expect(ChameleonCommand.writeNexWatchToT5577.value, 3052);

      expect(ChameleonCommand.setSecuraKeyEmulatorID.value, 5024);
      expect(ChameleonCommand.getSecuraKeyEmulatorID.value, 5025);
      expect(ChameleonCommand.setNexWatchEmulatorID.value, 5036);
      expect(ChameleonCommand.getNexWatchEmulatorID.value, 5037);
    });

    test('Card models validate preambles and decode fields', () {
      final sk = SecuraKeyCard.fromBytes(Uint8List.fromList(
          [0x7F, 0xCA, 0x00, 0x00, 0x00, 0x00, 0x00, 0x7B, 0x11, 0xD7, 0x00, 0x00]));
      expect(sk.hasValidPreamble, isTrue);

      final gal = GallagherCard.fromBytes(Uint8List.fromList(
          [0x7F, 0xEA, 0x20, 0x55, 0xA8, 0x01, 0x42, 0x90, 0x12, 0x34, 0x56, 0x78]));
      expect(gal.hasValidPreamble, isTrue);

      final presco = PrescoCard.fromBytes(Uint8List.fromList([
        0x10, 0xD0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x55, 0x55, 0x55, 0x55, 0x55, 0x55, 0x55, 0x55,
      ]));
      expect(presco.hasValidPreamble, isTrue);

      final visa = Visa2000Card.fromBytes(Uint8List.fromList(
          [0x56, 0x49, 0x53, 0x32, 0x00, 0x01, 0x23, 0x45, 0x67, 0x00, 0x00, 0x00]));
      expect(visa.hasValidHeader, isTrue);
      expect(visa.hasValidChecksum, isTrue);
      expect(visa.cardId, 0x00012345);
      expect(visa.toViewableString(), contains('ID: 74565'));

      final noralsy = NoralsyCard.fromBytes(Uint8List.fromList(
          [0xBB, 0x02, 0x12, 0x34, 0x56, 0x78, 0x20, 0x26, 0x00, 0x00, 0x00, 0x00]));
      expect(noralsy.hasValidHeader, isTrue);

      final keri = KeriCard.fromBytes(Uint8List.fromList(
          [0xE0, 0x00, 0x00, 0x00, 0x80, 0x12, 0x34, 0x56]));
      expect(keri.hasValidPreamble, isTrue);
      expect(keri.internalId, 0x00123456);
      expect(keri.toViewableString(), contains('Keri ID: 1193046'));

      final nex = NexWatchCard.fromBytes(Uint8List.fromList(
          [0x56, 0x00, 0x00, 0x00, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0]));
      expect(nex.hasValidHeader, isTrue);
    });

    test('getTagTypesByFrequency and getLFCardFromUID resolve all 7 types', () {
      final lfTypes = getTagTypesByFrequency(TagFrequency.lf);
      for (final t in [
        TagType.securakey,
        TagType.gallagher,
        TagType.presco,
        TagType.visa2000,
        TagType.noralsy,
        TagType.keri,
        TagType.nexwatch,
      ]) {
        expect(lfTypes, contains(t));
      }
      expect(getLFCardFromUID(TagType.securakey, '7FCA00000000007B11D70000'),
          isA<SecuraKeyCard>());
      expect(getLFCardFromUID(TagType.gallagher, '7FEA2055A801429012345678'),
          isA<GallagherCard>());
      expect(
          getLFCardFromUID(
              TagType.presco, '10D00000000000005555555555555555'),
          isA<PrescoCard>());
      expect(getLFCardFromUID(TagType.visa2000, '564953320001234567000000'),
          isA<Visa2000Card>());
      expect(getLFCardFromUID(TagType.noralsy, 'BB0212345678202600000000'),
          isA<NoralsyCard>());
      expect(getLFCardFromUID(TagType.keri, 'E000000080123456'),
          isA<KeriCard>());
      expect(getLFCardFromUID(TagType.nexwatch, '56000000123456789ABCDEF0'),
          isA<NexWatchCard>());
    });
  });
}

import 'dart:convert';
import 'dart:typed_data';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/general.dart';
import 'package:chameleonultragui/helpers/mifare_classic/general.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:chameleonultragui/sharedprefsprovider.dart';

CardSave pm3JsonToCardSave(String json) {
  Map<String, dynamic> data = jsonDecode(json);

  final String id = const Uuid().v4();
  final String uid = data['Card']['UID'] as String;
  String sakString = data['Card']['SAK'] as String;
  final int sak = hexToBytes(sakString)[0];
  String atqaString = data['Card']['ATQA'] as String;
  final List<int> atqa = [
    int.parse(atqaString.substring(2), radix: 16),
    int.parse(atqaString.substring(0, 2), radix: 16)
  ];
  final List<int> ats = [];
  final String name = uid;
  const Color color = Colors.deepOrange;
  final TagType tag;
  List<Uint8List> tagData = [];

  List<String> blocks = [];
  Map<String, dynamic> blockData = data['blocks'] as Map<String, dynamic>;
  for (int i = 0; blockData.containsKey(i.toString()); i++) {
    blocks.add(blockData[i.toString()] as String);
  }

  //Check if a block has more than 16 Bytes, Ultralight, return as unknown
  if (blocks[0].length > 32) {
    tag = TagType.unknown;
  } else {
    tag = mfClassicGetChameleonTagType(
        mfClassicGetCardTypeByBlockCount(blocks.length));
  }

  for (var block in blocks) {
    tagData.add(hexToBytes(block));
  }

  return CardSave(
      id: id,
      uid: uid,
      sak: sak,
      name: name,
      tag: tag,
      data: tagData,
      color: color,
      ats: Uint8List.fromList(ats),
      atqa: Uint8List.fromList(atqa));
}

CardSave flipperNfcToCardSave(String data) {
  final String id = const Uuid().v4();
  final String uid = RegExp(r'UID:\s+([\dA-Fa-f ]+)')
      .firstMatch(data)!
      .group(1)!
      .trim();
  final sakMatch = RegExp(r'SAK:\s+([\dA-Fa-f ]+)').firstMatch(data);
  final int sak = sakMatch != null ? hexToBytes(sakMatch.group(1)!)[0] : 0;

  final atqaMatch = RegExp(r'ATQA:\s+([\dA-Fa-f ]+)').firstMatch(data);
  final Uint8List atqaBytes = atqaMatch != null
      ? hexToBytes(atqaMatch.group(1)!)
      : Uint8List.fromList([0x00, 0x00]);
  final List<int> atqa = atqaBytes.length >= 2
      ? [atqaBytes[0], atqaBytes[1]]
      : [0x00, 0x00];

  final atsMatch = RegExp(r'ATS:\s+([\dA-Fa-f ]+)').firstMatch(data);
  final Uint8List ats =
      atsMatch != null ? hexToBytes(atsMatch.group(1)!) : Uint8List(0);

  final deviceTypeMatch = RegExp(r'Device type:\s*(.*)').firstMatch(data);
  final deviceType = (deviceTypeMatch?.group(1) ?? '').trim().toLowerCase();

  final String name = uid;
  const Color color = Colors.deepOrange;
  final List<Uint8List> tagData = [];
  final List<String> blocks = [];
  final List<String> pages = [];

  for (final rawLine in data.split('\n')) {
    final line = rawLine.trim();
    if (line.startsWith('Block ')) {
      final colonIdx = line.indexOf(':');
      if (colonIdx != -1) {
        blocks.add(line.substring(colonIdx + 1).trim().replaceAll('?', '0'));
      }
    } else if (line.startsWith('Page ')) {
      final colonIdx = line.indexOf(':');
      if (colonIdx != -1) {
        pages.add(line.substring(colonIdx + 1).trim().replaceAll('?', '0'));
      }
    }
  }

  TagType tag;
  if (deviceType.contains('desfire')) {
    tag = TagType.desfire;
  } else if (deviceType.contains('mifare plus')) {
    tag = TagType.mifarePlus;
    for (final block in blocks) {
      tagData.add(hexToBytes(block));
    }
  } else if (deviceType.contains('st25ta') || deviceType.contains('type 4')) {
    tag = TagType.st25ta;
  } else if (pages.isNotEmpty) {
    final ulTypeMatch =
        RegExp(r'NTAG/Ultralight type:\s*(.*)').firstMatch(data);
    final ulType = (ulTypeMatch?.group(1) ?? '').trim().toLowerCase();
    if (ulType.contains('ntag213')) {
      tag = TagType.ntag213;
    } else if (ulType.contains('ntag215')) {
      tag = TagType.ntag215;
    } else if (ulType.contains('ntag216')) {
      tag = TagType.ntag216;
    } else if (ulType.contains('ntag210')) {
      tag = TagType.ntag210;
    } else if (ulType.contains('ntag212')) {
      tag = TagType.ntag212;
    } else if (ulType.contains('ultralight c')) {
      tag = TagType.ultralightC;
    } else if (ulType.contains('ev1') && pages.length <= 24) {
      tag = TagType.ultralight11;
    } else if (ulType.contains('ev1')) {
      tag = TagType.ultralight21;
    } else if (pages.length == 45) {
      tag = TagType.ntag213;
    } else if (pages.length == 135) {
      tag = TagType.ntag215;
    } else if (pages.length == 231) {
      tag = TagType.ntag216;
    } else {
      tag = TagType.ultralight;
    }
    for (final page in pages) {
      tagData.add(hexToBytes(page));
    }
  } else if (blocks.isNotEmpty) {
    if (blocks[0].replaceAll(' ', '').length > 32) {
      tag = TagType.unknown;
    } else {
      tag = mfClassicGetChameleonTagType(
          mfClassicGetCardTypeByBlockCount(blocks.length));
    }
    for (final block in blocks) {
      tagData.add(hexToBytes(block));
    }
  } else if (deviceType.contains('iso14443-4') || (sak & 0x20) != 0) {
    tag = TagType.hf14a4;
  } else {
    tag = TagType.unknown;
  }

  return CardSave(
      id: id,
      uid: uid,
      sak: sak,
      name: name,
      tag: tag,
      data: tagData,
      color: color,
      ats: ats,
      atqa: Uint8List.fromList(atqa));
}

CardSave mctToCardSave(String data) {
  final String id = const Uuid().v4();
  final String uid = data.split("\n")[1].substring(0, 8);
  final int sak = hexToBytes(data.split("\n")[1].substring(10, 12))[0];
  String atqaString = data.split("\n")[1].substring(12, 16);
  final List<int> atqa = [
    int.parse(atqaString.substring(2), radix: 16),
    int.parse(atqaString.substring(0, 2), radix: 16)
  ];
  final List<int> ats = [];
  final String name = uid;
  const Color color = Colors.deepOrange;
  final TagType tag;
  List<Uint8List> tagData = [];
  List<String> blocks = [];
  for (var block in data.split("\n")) {
    if (!block.startsWith("+Sector")) {
      blocks.add(block.trim());
    }
  }

  //Check if a block has more than 16 Bytes, Ultralight, return as unknown
  if (blocks[0].replaceAll(' ', '').length > 32) {
    tag = TagType.unknown;
  } else {
    tag = mfClassicGetChameleonTagType(
        mfClassicGetCardTypeByBlockCount(blocks.length));
  }

  for (var block in blocks) {
    tagData.add(hexToBytes(block));
  }

  return CardSave(
      id: id,
      uid: uid,
      sak: sak,
      name: name,
      tag: tag,
      data: tagData,
      color: color,
      ats: Uint8List.fromList(ats),
      atqa: Uint8List.fromList(atqa));
}

CardSave flipperRfidToCardSave(String data) {
  final String id = const Uuid().v4();
  final String type =
      RegExp(r'Key type:\s+(.*)').firstMatch(data)!.group(1)!.trim();
  const Color color = Colors.deepOrange;

  final TagType tag;
  String uid = RegExp(r'Data:\s+([\dA-Fa-f ]+)')
      .firstMatch(data)!
      .group(1)!
      .trim();

  switch (type) {
    case 'EM4100':
      tag = TagType.em410X64;
      break;
    case 'EM4100/32':
      tag = TagType.em410X32;
      break;
    case 'EM4100/16':
      tag = TagType.em410X16;
      break;
    case 'H10301':
      tag = TagType.hidProx;
      uid = HIDCard(
              hidType: 1,
              facilityCode: hexToBytes(uid)[0],
              uid: Uint8List.fromList(
                  [0, 0, 0, ...hexToBytes(uid).sublist(1, 3)]),
              issueLevel: 0,
              oem: 0)
          .toString();
      break;
    case 'Indala26':
    case 'Indala':
      tag = TagType.indala;
      break;
    case 'IoProxXSF':
      tag = TagType.ioProx;
      break;
    case 'AWID':
      tag = TagType.awid;
      break;
    case 'FDX-B':
      tag = TagType.fdxb;
      break;
    case 'Pyramid':
      tag = TagType.pyramid;
      break;
    case 'Viking':
      tag = TagType.viking;
      break;
    case 'Jablotron':
      tag = TagType.jablotron;
      break;
    case 'Paradox':
      tag = TagType.paradox;
      break;
    case 'PAC/Stanley':
      tag = TagType.pac;
      break;
    case 'Keri':
      tag = TagType.keri;
      break;
    case 'Gallagher':
      tag = TagType.gallagher;
      break;
    case 'Nexwatch':
    case 'NexWatch':
      tag = TagType.nexwatch;
      break;
    case 'SecuraKey':
      tag = TagType.securakey;
      break;
    case 'Noralsy':
      tag = TagType.noralsy;
      break;
    case 'Visa2000':
      tag = TagType.visa2000;
      break;
    case 'Presco':
      tag = TagType.presco;
      break;
    case 'IDTECK':
      tag = TagType.idteck;
      break;
    default:
      tag = TagType.unknown;
  }

  return CardSave(id: id, uid: uid, name: uid, tag: tag, color: color);
}

/// Exports an LF [CardSave] into Flipper Zero `.rfid` text format.
String? cardSaveToFlipperRfid(CardSave card) {
  if (chameleonTagToFrequency(card.tag) != TagFrequency.lf) return null;

  String keyType;
  String formattedData = bytesToHexSpace(hexToBytes(card.uid)).toUpperCase();

  switch (card.tag) {
    case TagType.em410X:
    case TagType.em410X64:
    case TagType.em410XElectra:
      keyType = 'EM4100';
      break;
    case TagType.em410X32:
      keyType = 'EM4100/32';
      break;
    case TagType.em410X16:
      keyType = 'EM4100/16';
      break;
    case TagType.hidProx:
      keyType = 'H10301';
      try {
        final hid = HIDCard.fromUID(card.uid);
        formattedData = bytesToHexSpace(Uint8List.fromList([
          hid.facilityCode & 0xFF,
          hid.uid[hid.uid.length - 2],
          hid.uid[hid.uid.length - 1],
        ])).toUpperCase();
      } catch (_) {}
      break;
    case TagType.indala:
      keyType = 'Indala26';
      break;
    case TagType.ioProx:
      keyType = 'IoProxXSF';
      break;
    case TagType.awid:
      keyType = 'AWID';
      break;
    case TagType.fdxb:
      keyType = 'FDX-B';
      break;
    case TagType.pyramid:
      keyType = 'Pyramid';
      break;
    case TagType.viking:
      keyType = 'Viking';
      break;
    case TagType.jablotron:
      keyType = 'Jablotron';
      break;
    case TagType.paradox:
      keyType = 'Paradox';
      break;
    case TagType.pac:
      keyType = 'PAC/Stanley';
      break;
    case TagType.keri:
      keyType = 'Keri';
      break;
    case TagType.gallagher:
      keyType = 'Gallagher';
      break;
    case TagType.nexwatch:
      keyType = 'Nexwatch';
      break;
    case TagType.securakey:
      keyType = 'SecuraKey';
      break;
    case TagType.noralsy:
      keyType = 'Noralsy';
      break;
    case TagType.visa2000:
      keyType = 'Visa2000';
      break;
    case TagType.presco:
      keyType = 'Presco';
      break;
    case TagType.idteck:
      keyType = 'IDTECK';
      break;
    default:
      return null;
  }

  return 'Filetype: Flipper RFID key\n'
      'Version: 1\n'
      'Key type: $keyType\n'
      'Data: $formattedData\n';
}

/// Exports an HF [CardSave] into Flipper Zero `.nfc` text format.
String? cardSaveToFlipperNfc(CardSave card) {
  if (chameleonTagToFrequency(card.tag) != TagFrequency.hf) return null;

  final buf = StringBuffer()
    ..writeln('Filetype: Flipper NFC device')
    ..writeln('Version: 4');

  String deviceType;
  if (isMifareClassic(card.tag)) {
    deviceType = 'Mifare Classic';
  } else if (card.tag == TagType.desfire) {
    deviceType = 'Mifare DESFire';
  } else if (card.tag == TagType.mifarePlus) {
    deviceType = 'Mifare Plus';
  } else if (card.tag == TagType.st25ta) {
    deviceType = 'ST25TA';
  } else if (card.tag == TagType.hf14a4 || card.tag == TagType.seos) {
    deviceType = 'ISO14443-4A';
  } else {
    deviceType = 'NTAG/Ultralight';
  }

  buf.writeln('Device type: $deviceType');
  buf.writeln('UID: ${bytesToHexSpace(hexToBytes(card.uid)).toUpperCase()}');
  final atqa = card.atqa.length >= 2 ? card.atqa : Uint8List.fromList([0, 0]);
  buf.writeln('ATQA: ${bytesToHexSpace(atqa).toUpperCase()}');
  buf.writeln(
      'SAK: ${card.sak.toRadixString(16).padLeft(2, '0').toUpperCase()}');
  if (card.ats.isNotEmpty) {
    buf.writeln('ATS: ${bytesToHexSpace(card.ats).toUpperCase()}');
  }

  if (isMifareClassic(card.tag)) {
    final sizeLabel = switch (card.tag) {
      TagType.mifareMini => 'MINI',
      TagType.mifare1K => '1K',
      TagType.mifare2K => '2K',
      TagType.mifare4K => '4K',
      _ => '1K',
    };
    buf.writeln('Mifare Classic type: $sizeLabel');
    buf.writeln('Data format version: 2');
    for (int i = 0; i < card.data.length; i++) {
      final blockHex = card.data[i].isEmpty
          ? List.filled(16, '??').join(' ')
          : bytesToHexSpace(card.data[i]).toUpperCase();
      buf.writeln('Block $i: $blockHex');
    }
  } else if (card.tag == TagType.mifarePlus && card.data.isNotEmpty) {
    for (int i = 0; i < card.data.length; i++) {
      if (card.data[i].length == 16) {
        buf.writeln(
            'Block $i: ${bytesToHexSpace(card.data[i]).toUpperCase()}');
      }
    }
  } else if (deviceType == 'NTAG/Ultralight' && card.data.isNotEmpty) {
    buf.writeln('Pages total: ${card.data.length}');
    buf.writeln('Pages read: ${card.data.length}');
    for (int i = 0; i < card.data.length; i++) {
      final pageHex = card.data[i].isEmpty
          ? '00 00 00 00'
          : bytesToHexSpace(card.data[i]).toUpperCase();
      buf.writeln('Page $i: $pageHex');
    }
  }

  return buf.toString();
}

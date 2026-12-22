import 'dart:convert';
import 'dart:typed_data';

import 'package:chameleonultragui/bridge/chameleon.dart';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/desfire/desfire.dart';
import 'package:chameleonultragui/helpers/ndef.dart';

/// Parsed NTAG 424 DNA SDM / SUN dynamic mirror parameters from a URI record.
class SdmUrlInspection {
  final String url;
  final Map<String, String> detectedParams;

  const SdmUrlInspection({
    required this.url,
    required this.detectedParams,
  });

  bool get hasSdmParameters => detectedParams.isNotEmpty;

  static SdmUrlInspection? inspectUri(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.queryParameters.isEmpty) return null;

    final found = <String, String>{};
    final hexRe = RegExp(r'^[0-9a-fA-F]+$');

    for (final entry in uri.queryParameters.entries) {
      final k = entry.key.toLowerCase();
      final v = entry.value;
      if (!hexRe.hasMatch(v)) continue;

      if ((k == 'picc_data' || k == 'p' || k == 'd') &&
          (v.length == 32 || v.length == 24)) {
        found['PICCData (${entry.key})'] = '$v (${v.length ~/ 2} B encrypted)';
      } else if ((k == 'cmac' || k == 'c' || k == 'm' || k == 'mac') &&
          v.length == 16) {
        found['SDMMAC (${entry.key})'] = '$v (8 B AES-CMAC)';
      } else if ((k == 'uid' || k == 'u') && (v.length == 14 || v.length == 8)) {
        found['UID Mirror (${entry.key})'] = v.toUpperCase();
      } else if ((k == 'ctr' || k == 'cnt' || k == 'counter') && v.length == 6) {
        final cnt = int.tryParse(v, radix: 16);
        found['Read Counter (${entry.key})'] =
            '0x${v.toUpperCase()}${cnt != null ? " ($cnt)" : ""}';
      } else if (k == 'e' && v.length >= 16 && v.length.isEven) {
        found['Encrypted File Data (${entry.key})'] =
            '$v (${v.length ~/ 2} B)';
      }
    }

    if (found.isEmpty) return null;
    return SdmUrlInspection(url: url, detectedParams: found);
  }
}

class Type4TagDump {
  final Uint8List uid;
  final Uint8List atqa;
  final int sak;
  final Uint8List ats;
  final String chipFamily;
  final DesfireVersionInfo? versionInfo;
  final Uint8List ccFile;
  final Uint8List ndefMessage;
  final List<NdefRecord> records;
  final SdmUrlInspection? sdmInspection;

  const Type4TagDump({
    required this.uid,
    required this.atqa,
    required this.sak,
    required this.ats,
    required this.chipFamily,
    this.versionInfo,
    required this.ccFile,
    required this.ndefMessage,
    required this.records,
    this.sdmInspection,
  });

  int get maxNdefSize {
    if (ccFile.length >= 13 && ccFile[7] == 0x04) {
      return (ccFile[11] << 8) | ccFile[12];
    }
    return 0;
  }

  bool get isReadOnly => ccFile.length >= 15 && ccFile[14] == 0xFF;
}

class Type4NdefReader {
  final IsoDepSession session;

  Type4NdefReader(this.session);

  static String classifyChip(DesfireVersionInfo? version, Uint8List uid) {
    if (version != null) {
      if (version.hwVendor == 0x04 && version.hwType == 0x04) {
        if (version.hwMajor == 0x30) {
          return version.hwSubType == 0x08
              ? 'NTAG 424 DNA TagTamper'
              : 'NTAG 424 DNA';
        }
        return 'NXP NTAG Type 4 (0x${version.hwMajor.toRadixString(16)})';
      }
      if (version.hwVendor == 0x04 && version.hwType == 0x01) {
        return version.productName;
      }
    }
    if (uid.length >= 2 && uid[0] == 0x02) {
      return 'STMicroelectronics ST25TA / M24SR';
    }
    return 'NFC Forum Type 4 Tag';
  }

  Future<Type4TagDump> readTag(
    CardData antiColl, {
    void Function(String status)? onProgress,
  }) async {
    DesfireVersionInfo? version;
    Uint8List ccFile = Uint8List(0);
    Uint8List ndefBytes = Uint8List(0);

    try {
      onProgress?.call('Checking GetVersion (NTAG 424 DNA / DESFire)...');
      try {
        version = await DesfireReader(session).getVersion();
      } catch (_) {}

      onProgress?.call('Selecting NFC Forum Type 4 NDEF App...');
      final selApp = await session.transceiveApdu(Uint8List.fromList([
        0x00, 0xA4, 0x04, 0x00, 0x07,
        0xD2, 0x76, 0x00, 0x00, 0x85, 0x01, 0x01, 0x00,
      ]));
      if (selApp.length < 2 ||
          selApp[selApp.length - 2] != 0x90 ||
          selApp[selApp.length - 1] != 0x00) {
        throw StateError('NDEF Type 4 Application (D2760000850101) not found');
      }

      onProgress?.call('Reading Capability Container (E103)...');
      await _selectFile(0xE103);
      ccFile = await _readBinary(0, 15);

      int ndefFid = 0xE104;
      int mle = 50;
      if (ccFile.length >= 11 && ccFile[7] == 0x04) {
        ndefFid = (ccFile[9] << 8) | ccFile[10];
        final ccMle = (ccFile[3] << 8) | ccFile[4];
        if (ccMle >= 16 && ccMle < mle) mle = ccMle;
      }

      onProgress?.call(
          'Reading NDEF File (0x${ndefFid.toRadixString(16).toUpperCase()})...');
      await _selectFile(ndefFid);
      final nlenBytes = await _readBinary(0, 2);
      if (nlenBytes.length == 2) {
        final nlen = (nlenBytes[0] << 8) | nlenBytes[1];
        if (nlen > 0 && nlen <= 8192) {
          final builder = BytesBuilder(copy: false);
          int off = 2;
          while (builder.length < nlen) {
            final rem = nlen - builder.length;
            final chunkLen = rem < mle ? rem : mle;
            final chunk = await _readBinary(off, chunkLen);
            if (chunk.isEmpty) break;
            builder.add(chunk);
            off += chunk.length;
          }
          ndefBytes = builder.toBytes();
        }
      }
    } finally {
      await session.close();
    }

    List<NdefRecord> records = [];
    SdmUrlInspection? sdm;
    if (ndefBytes.isNotEmpty) {
      try {
        records = NdefCodec.decodeMessage(ndefBytes);
        for (final rec in records) {
          if (rec.kind == NdefRecordKind.uri) {
            sdm ??= SdmUrlInspection.inspectUri(rec.displayValue);
          }
        }
      } catch (_) {}
    }

    return Type4TagDump(
      uid: antiColl.uid,
      atqa: antiColl.atqa,
      sak: antiColl.sak,
      ats: antiColl.ats,
      chipFamily: classifyChip(version, antiColl.uid),
      versionInfo: version,
      ccFile: ccFile,
      ndefMessage: ndefBytes,
      records: records,
      sdmInspection: sdm,
    );
  }

  Future<void> _selectFile(int fid) async {
    final resp = await session.transceiveApdu(Uint8List.fromList([
      0x00, 0xA4, 0x00, 0x0C, 0x02, (fid >> 8) & 0xFF, fid & 0xFF,
    ]));
    if (resp.length < 2 ||
        resp[resp.length - 2] != 0x90 ||
        resp[resp.length - 1] != 0x00) {
      throw StateError(
          'SELECT file 0x${fid.toRadixString(16)} failed');
    }
  }

  Future<Uint8List> _readBinary(int offset, int len) async {
    final resp = await session.transceiveApdu(Uint8List.fromList([
      0x00, 0xB0, (offset >> 8) & 0xFF, offset & 0xFF, len & 0xFF,
    ]));
    if (resp.length < 2 ||
        resp[resp.length - 2] != 0x90 ||
        resp[resp.length - 1] != 0x00) {
      throw StateError('READ BINARY failed at offset $offset');
    }
    return resp.sublist(0, resp.length - 2);
  }
}

/// Encodes a single NFC Forum Well-Known URI record into an NDEF message.
Uint8List buildUriNdefMessage(String url) {
  int prefixCode = 0x00;
  String stripped = url;
  if (url.startsWith('https://www.')) {
    prefixCode = 0x02;
    stripped = url.substring('https://www.'.length);
  } else if (url.startsWith('http://www.')) {
    prefixCode = 0x01;
    stripped = url.substring('http://www.'.length);
  } else if (url.startsWith('https://')) {
    prefixCode = 0x04;
    stripped = url.substring('https://'.length);
  } else if (url.startsWith('http://')) {
    prefixCode = 0x03;
    stripped = url.substring('http://'.length);
  }
  final payload = Uint8List.fromList([prefixCode, ...utf8.encode(stripped)]);
  return _wrapSingleWellKnownRecord(0x55, payload);
}

/// Encodes a single NFC Forum Well-Known Text record into an NDEF message.
Uint8List buildTextNdefMessage(String text, {String lang = 'en'}) {
  final langBytes = ascii.encode(lang);
  final textBytes = utf8.encode(text);
  final payload = Uint8List.fromList([
    langBytes.length & 0x3F,
    ...langBytes,
    ...textBytes,
  ]);
  return _wrapSingleWellKnownRecord(0x54, payload);
}

Uint8List _wrapSingleWellKnownRecord(int typeByte, Uint8List payload) {
  if (payload.length <= 255) {
    return Uint8List.fromList([
      0xD1, // MB | ME | SR | TNF=0x01
      0x01,
      payload.length,
      typeByte,
      ...payload,
    ]);
  }
  final len = payload.length;
  return Uint8List.fromList([
    0xC1, // MB | ME | TNF=0x01 (non-SR 32-bit length)
    0x01,
    (len >> 24) & 0xFF,
    (len >> 16) & 0xFF,
    (len >> 8) & 0xFF,
    len & 0xFF,
    typeByte,
    ...payload,
  ]);
}

/// Uploads a Type 4 NDEF payload into an ST25TA HF emulation slot.
Future<void> uploadSt25taToSlot(
  ChameleonCommunicator communicator,
  int slot,
  Uint8List ndefMessage, {
  CardData? identity,
  bool readOnly = false,
  String? slotName,
}) async {
  await communicator.setReaderDeviceMode(false);
  await communicator.enableSlot(slot, TagFrequency.hf, true);
  await communicator.activateSlot(slot);
  await communicator.setSlotType(slot, TagType.st25ta);
  await communicator.setDefaultDataToSlot(slot, TagType.st25ta);

  if (identity != null) {
    await communicator.setMf1AntiCollision(identity);
  }
  await communicator.st25taSetNdef(ndefMessage, readOnly: readOnly);
  if (slotName != null && slotName.isNotEmpty) {
    await communicator.setSlotTagName(slot, slotName, TagFrequency.hf);
  }
  await communicator.saveSlotData();
}

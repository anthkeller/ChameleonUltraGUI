import 'dart:typed_data';

import 'package:chameleonultragui/bridge/chameleon.dart';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/general.dart';

/// Raw ISO14443-A transceive callback matching [ChameleonCommunicator.send14ARaw].
typedef Raw14ATransceive = Future<Uint8List> Function(
  Uint8List data, {
  int respTimeoutMs,
  bool activateRfField,
  bool waitResponse,
  bool appendCrc,
  bool autoSelect,
  bool keepRfField,
  bool checkResponseCrc,
});

/// Stateful ISO14443-4 (ISO-DEP / T=CL) session over Chameleon's HF14A raw API.
///
/// Manages I-block PCB toggling, S(WTX) waiting-time extension replies, and
/// PICC->PCD I-block chaining while keeping the RF field energized across a
/// sequence of APDUs.
class IsoDepSession {
  final Raw14ATransceive _transceive;
  final int timeoutMs;
  bool _selected = false;
  int _blockNumber = 0;

  IsoDepSession(this._transceive, {this.timeoutMs = 500});

  factory IsoDepSession.fromCommunicator(ChameleonCommunicator communicator,
      {int timeoutMs = 500}) {
    return IsoDepSession(
      (
        Uint8List data, {
        int respTimeoutMs = 500,
        bool activateRfField = true,
        bool waitResponse = true,
        bool appendCrc = true,
        bool autoSelect = true,
        bool keepRfField = false,
        bool checkResponseCrc = true,
      }) =>
          communicator.send14ARaw(
        data,
        respTimeoutMs: respTimeoutMs,
        activateRfField: activateRfField,
        waitResponse: waitResponse,
        appendCrc: appendCrc,
        autoSelect: autoSelect,
        keepRfField: keepRfField,
        checkResponseCrc: checkResponseCrc,
      ),
      timeoutMs: timeoutMs,
    );
  }

  /// Sends one APDU over T=CL and returns the reassembled response payload
  /// (with ISO14443-4 PCB stripped).
  Future<Uint8List> transceiveApdu(Uint8List apdu) async {
    final pcb = 0x02 | (_blockNumber & 0x01);
    final frame = Uint8List(1 + apdu.length)
      ..[0] = pcb
      ..setRange(1, 1 + apdu.length, apdu);

    var response = await _sendFrame(frame, firstFrame: !_selected);
    _selected = true;

    // Handle S(WTX) waiting-time extension requests (PCB 0xF2).
    int wtxCount = 0;
    while (response.length >= 2 && (response[0] & 0xF7) == 0xF2) {
      if (++wtxCount > 16) {
        throw const FormatException('Too many ISO-DEP WTX extensions');
      }
      final wtxReply = Uint8List.fromList([0xF2, response[1] & 0x3F]);
      response = await _sendFrame(wtxReply, firstFrame: false);
    }

    if (response.isEmpty) {
      throw const FormatException('Empty ISO-DEP response');
    }

    final result = BytesBuilder(copy: false);
    int chainCount = 0;
    while (true) {
      final respPcb = response[0];
      if ((respPcb & 0xC0) != 0x00) {
        throw FormatException(
            'Unexpected ISO-DEP PCB 0x${respPcb.toRadixString(16)}');
      }
      // Skip PCB (and optional CID/NAD if present).
      int payloadStart = 1;
      if ((respPcb & 0x08) != 0) payloadStart++;
      if ((respPcb & 0x04) != 0) payloadStart++;
      if (payloadStart <= response.length) {
        result.add(response.sublist(payloadStart));
      }

      _blockNumber ^= 1;

      final chaining = (respPcb & 0x10) != 0;
      if (!chaining) {
        break;
      }
      if (++chainCount > 64) {
        throw const FormatException('ISO-DEP chaining limit exceeded');
      }
      // Request next chained I-block with R(ACK).
      final ack = Uint8List.fromList([0xA2 | (_blockNumber & 0x01)]);
      response = await _sendFrame(ack, firstFrame: false);
      while (response.length >= 2 && (response[0] & 0xF7) == 0xF2) {
        final wtxReply = Uint8List.fromList([0xF2, response[1] & 0x3F]);
        response = await _sendFrame(wtxReply, firstFrame: false);
      }
      if (response.isEmpty) {
        throw const FormatException('Empty chained ISO-DEP response');
      }
    }

    return result.toBytes();
  }

  Future<Uint8List> _sendFrame(Uint8List frame, {required bool firstFrame}) {
    return _transceive(
      frame,
      respTimeoutMs: timeoutMs,
      activateRfField: firstFrame,
      waitResponse: true,
      appendCrc: true,
      autoSelect: firstFrame,
      keepRfField: true,
      checkResponseCrc: true,
    );
  }

  /// Turns off the RF field after finishing a DESFire session.
  Future<void> close() async {
    if (!_selected) return;
    _selected = false;
    try {
      await _transceive(
        Uint8List(0),
        respTimeoutMs: 50,
        activateRfField: false,
        waitResponse: false,
        appendCrc: false,
        autoSelect: false,
        keepRfField: false,
        checkResponseCrc: false,
      );
    } catch (_) {}
  }
}

/// DESFire status codes returned in SW2 (for ISO-wrapped `0x91 <status>`).
class DesfireStatus {
  static const int ok = 0x00;
  static const int noChanges = 0x0C;
  static const int outOfEeprom = 0x0E;
  static const int illegalCommand = 0x1C;
  static const int integrityError = 0x1E;
  static const int noSuchKey = 0x40;
  static const int lengthError = 0x7E;
  static const int permissionDenied = 0x9D;
  static const int parameterError = 0x9E;
  static const int appNotFound = 0xA0;
  static const int authError = 0xAE;
  static const int additionalFrame = 0xAF;
  static const int boundaryError = 0xBE;
  static const int commandAborted = 0xCA;
  static const int fileNotFound = 0xF0;

  static String describe(int status) {
    switch (status) {
      case ok:
        return 'OK';
      case noChanges:
        return 'No changes';
      case outOfEeprom:
        return 'Out of EEPROM';
      case illegalCommand:
        return 'Illegal command';
      case integrityError:
        return 'Integrity error';
      case noSuchKey:
        return 'No such key';
      case lengthError:
        return 'Length error';
      case permissionDenied:
        return 'Permission denied';
      case parameterError:
        return 'Parameter error';
      case appNotFound:
        return 'Application not found';
      case authError:
        return 'Authentication error';
      case additionalFrame:
        return 'Additional frame';
      case boundaryError:
        return 'Boundary error';
      case commandAborted:
        return 'Command aborted';
      case fileNotFound:
        return 'File not found';
      default:
        return 'Status 0x${status.toRadixString(16).padLeft(2, '0').toUpperCase()}';
    }
  }
}

class DesfireVersionInfo {
  final int hwVendor;
  final int hwType;
  final int hwSubType;
  final int hwMajor;
  final int hwMinor;
  final int hwStorageCode;
  final int hwProtocol;

  final int swVendor;
  final int swType;
  final int swSubType;
  final int swMajor;
  final int swMinor;
  final int swStorageCode;
  final int swProtocol;

  final Uint8List uid;
  final Uint8List batchNumber;
  final int productionWeek;
  final int productionYear;

  const DesfireVersionInfo({
    required this.hwVendor,
    required this.hwType,
    required this.hwSubType,
    required this.hwMajor,
    required this.hwMinor,
    required this.hwStorageCode,
    required this.hwProtocol,
    required this.swVendor,
    required this.swType,
    required this.swSubType,
    required this.swMajor,
    required this.swMinor,
    required this.swStorageCode,
    required this.swProtocol,
    required this.uid,
    required this.batchNumber,
    required this.productionWeek,
    required this.productionYear,
  });

  factory DesfireVersionInfo.fromBytes(Uint8List bytes) {
    if (bytes.length < 28) {
      throw FormatException(
          'Expected 28 bytes for DESFire GetVersion, got ${bytes.length}');
    }
    return DesfireVersionInfo(
      hwVendor: bytes[0],
      hwType: bytes[1],
      hwSubType: bytes[2],
      hwMajor: bytes[3],
      hwMinor: bytes[4],
      hwStorageCode: bytes[5],
      hwProtocol: bytes[6],
      swVendor: bytes[7],
      swType: bytes[8],
      swSubType: bytes[9],
      swMajor: bytes[10],
      swMinor: bytes[11],
      swStorageCode: bytes[12],
      swProtocol: bytes[13],
      uid: Uint8List.fromList(bytes.sublist(14, 21)),
      batchNumber: Uint8List.fromList(bytes.sublist(21, 26)),
      productionWeek: _bcdToInt(bytes[26]),
      productionYear: 2000 + _bcdToInt(bytes[27]),
    );
  }

  static int _bcdToInt(int b) => ((b >> 4) & 0x0F) * 10 + (b & 0x0F);

  static int _intToBcd(int v) => (((v ~/ 10) % 10) << 4) | (v % 10);

  Uint8List toRawBytes() => Uint8List.fromList([
        hwVendor,
        hwType,
        hwSubType,
        hwMajor,
        hwMinor,
        hwStorageCode,
        hwProtocol,
        swVendor,
        swType,
        swSubType,
        swMajor,
        swMinor,
        swStorageCode,
        swProtocol,
        ...uid.take(7),
        ...List.filled(uid.length < 7 ? 7 - uid.length : 0, 0),
        ...batchNumber.take(5),
        ...List.filled(batchNumber.length < 5 ? 5 - batchNumber.length : 0, 0),
        _intToBcd(productionWeek),
        _intToBcd(productionYear % 100),
      ]);

  String get vendorName => hwVendor == 0x04
      ? 'NXP Semiconductors'
      : 'Vendor 0x${hwVendor.toRadixString(16).padLeft(2, '0').toUpperCase()}';

  int get storageBytes => 1 << (hwStorageCode >> 1);

  String get storageDescription {
    final bytes = storageBytes;
    final exact = (hwStorageCode & 0x01) == 0;
    final label = bytes >= 1024 ? '${bytes ~/ 1024} KB' : '$bytes B';
    return exact ? label : '>$label';
  }

  String get productName {
    if (hwVendor == 0x04 && hwType == 0x01) {
      if (hwMajor == 0x00) return 'MIFARE DESFire (D40)';
      if (hwMajor == 0x01) return 'MIFARE DESFire EV1';
      if (hwMajor == 0x12 || hwMajor == 0x02) return 'MIFARE DESFire EV2';
      if (hwMajor == 0x33 || hwMajor == 0x03) return 'MIFARE DESFire EV3';
    }
    if (hwVendor == 0x04 && hwType == 0x08) {
      return 'MIFARE DESFire Light';
    }
    return 'DESFire (Type 0x${hwType.toRadixString(16)} v$hwMajor.$hwMinor)';
  }

  Map<String, dynamic> toJson() => {
        'product': productName,
        'vendor': vendorName,
        'hardwareVersion': '$hwMajor.$hwMinor',
        'softwareVersion': '$swMajor.$swMinor',
        'storage': storageDescription,
        'uid': bytesToHexSpace(uid),
        'batch': bytesToHexSpace(batchNumber),
        'productionDate': 'W${productionWeek.toString().padLeft(2, '0')}/$productionYear',
      };
}

enum DesfireKeyType { des2k3des, tdes3k, aes }

class DesfireKeySettings {
  final int settingsByte;
  final int maxKeyCountByte;

  const DesfireKeySettings({
    required this.settingsByte,
    required this.maxKeyCountByte,
  });

  int get maxKeys => maxKeyCountByte & 0x0F;

  DesfireKeyType get keyType {
    final flag = maxKeyCountByte & 0xC0;
    if (flag == 0x80) return DesfireKeyType.aes;
    if (flag == 0x40) return DesfireKeyType.tdes3k;
    return DesfireKeyType.des2k3des;
  }

  String get keyTypeName {
    switch (keyType) {
      case DesfireKeyType.aes:
        return 'AES-128';
      case DesfireKeyType.tdes3k:
        return '3K3DES';
      case DesfireKeyType.des2k3des:
        return 'DES / 2K3DES';
    }
  }

  bool get allowChangeMasterKey => (settingsByte & 0x01) != 0;
  bool get allowListingWithoutMasterKey => (settingsByte & 0x02) != 0;
  bool get allowCreateDeleteWithoutMasterKey => (settingsByte & 0x04) != 0;
  bool get configurationChangeable => (settingsByte & 0x08) != 0;

  Map<String, dynamic> toJson() => {
        'settings': '0x${settingsByte.toRadixString(16).padLeft(2, '0').toUpperCase()}',
        'maxKeys': maxKeys,
        'cipher': keyTypeName,
        'allowListingWithoutAuth': allowListingWithoutMasterKey,
        'configurationChangeable': configurationChangeable,
      };
}

enum DesfireFileType {
  standardData,
  backupData,
  valueFile,
  linearRecord,
  cyclicRecord,
  unknown,
}

enum DesfireCommMode { plain, maced, encrypted, unknown }

class DesfireFileSettings {
  final int fileId;
  final int rawFileType;
  final int rawCommMode;
  final int accessRightsLow;
  final int accessRightsHigh;
  final int? fileSize;
  final int? lowerLimit;
  final int? upperLimit;
  final int? limitedCreditValue;
  final int? recordSize;
  final int? maxRecords;
  final int? currentRecords;

  const DesfireFileSettings({
    required this.fileId,
    required this.rawFileType,
    required this.rawCommMode,
    required this.accessRightsLow,
    required this.accessRightsHigh,
    this.fileSize,
    this.lowerLimit,
    this.upperLimit,
    this.limitedCreditValue,
    this.recordSize,
    this.maxRecords,
    this.currentRecords,
  });

  factory DesfireFileSettings.fromBytes(int fileId, Uint8List bytes) {
    if (bytes.length < 4) {
      throw FormatException(
          'DESFire file settings too short (${bytes.length} bytes)');
    }
    final type = bytes[0];
    final comm = bytes[1];
    final arLow = bytes[2];
    final arHigh = bytes[3];

    if ((type == 0x00 || type == 0x01) && bytes.length >= 7) {
      final size = bytes[4] | (bytes[5] << 8) | (bytes[6] << 16);
      return DesfireFileSettings(
        fileId: fileId,
        rawFileType: type,
        rawCommMode: comm,
        accessRightsLow: arLow,
        accessRightsHigh: arHigh,
        fileSize: size,
      );
    }

    if (type == 0x02 && bytes.length >= 16) {
      final bd = ByteData.sublistView(bytes);
      return DesfireFileSettings(
        fileId: fileId,
        rawFileType: type,
        rawCommMode: comm,
        accessRightsLow: arLow,
        accessRightsHigh: arHigh,
        lowerLimit: bd.getInt32(4, Endian.little),
        upperLimit: bd.getInt32(8, Endian.little),
        limitedCreditValue: bd.getInt32(12, Endian.little),
      );
    }

    if ((type == 0x03 || type == 0x04) && bytes.length >= 13) {
      final recSize = bytes[4] | (bytes[5] << 8) | (bytes[6] << 16);
      final maxRec = bytes[7] | (bytes[8] << 8) | (bytes[9] << 16);
      final curRec = bytes[10] | (bytes[11] << 8) | (bytes[12] << 16);
      return DesfireFileSettings(
        fileId: fileId,
        rawFileType: type,
        rawCommMode: comm,
        accessRightsLow: arLow,
        accessRightsHigh: arHigh,
        recordSize: recSize,
        maxRecords: maxRec,
        currentRecords: curRec,
      );
    }

    return DesfireFileSettings(
      fileId: fileId,
      rawFileType: type,
      rawCommMode: comm,
      accessRightsLow: arLow,
      accessRightsHigh: arHigh,
    );
  }

  DesfireFileType get fileType {
    switch (rawFileType) {
      case 0x00:
        return DesfireFileType.standardData;
      case 0x01:
        return DesfireFileType.backupData;
      case 0x02:
        return DesfireFileType.valueFile;
      case 0x03:
        return DesfireFileType.linearRecord;
      case 0x04:
        return DesfireFileType.cyclicRecord;
      default:
        return DesfireFileType.unknown;
    }
  }

  String get fileTypeName {
    switch (fileType) {
      case DesfireFileType.standardData:
        return 'Standard Data';
      case DesfireFileType.backupData:
        return 'Backup Data';
      case DesfireFileType.valueFile:
        return 'Value';
      case DesfireFileType.linearRecord:
        return 'Linear Record';
      case DesfireFileType.cyclicRecord:
        return 'Cyclic Record';
      case DesfireFileType.unknown:
        return 'Unknown (0x${rawFileType.toRadixString(16)})';
    }
  }

  DesfireCommMode get commMode {
    switch (rawCommMode & 0x03) {
      case 0x00:
      case 0x02:
        return DesfireCommMode.plain;
      case 0x01:
        return DesfireCommMode.maced;
      case 0x03:
        return DesfireCommMode.encrypted;
      default:
        return DesfireCommMode.unknown;
    }
  }

  String get commModeName {
    switch (commMode) {
      case DesfireCommMode.plain:
        return 'Plain';
      case DesfireCommMode.maced:
        return 'MACed';
      case DesfireCommMode.encrypted:
        return 'Encrypted';
      case DesfireCommMode.unknown:
        return 'Unknown';
    }
  }

  int get readKey => (accessRightsHigh >> 4) & 0x0F;
  int get writeKey => accessRightsHigh & 0x0F;
  int get readWriteKey => (accessRightsLow >> 4) & 0x0F;
  int get changeKey => accessRightsLow & 0x0F;

  bool get isFreeRead => readKey == 0x0E || readWriteKey == 0x0E;

  static String formatAccessKey(int nibble) {
    if (nibble == 0x0E) return 'Free';
    if (nibble == 0x0F) return 'Deny';
    return 'Key $nibble';
  }

  String get accessSummary =>
      'R:${formatAccessKey(readKey)}  W:${formatAccessKey(writeKey)}  '
      'RW:${formatAccessKey(readWriteKey)}  Chg:${formatAccessKey(changeKey)}';

  Map<String, dynamic> toJson() => {
        'fileId': fileId,
        'type': fileTypeName,
        'commMode': commModeName,
        'access': accessSummary,
        if (fileSize != null) 'size': fileSize,
        if (lowerLimit != null) 'lowerLimit': lowerLimit,
        if (upperLimit != null) 'upperLimit': upperLimit,
        if (recordSize != null) 'recordSize': recordSize,
        if (maxRecords != null) 'maxRecords': maxRecords,
        if (currentRecords != null) 'currentRecords': currentRecords,
      };
}

class DesfireFileDump {
  final int fileId;
  final DesfireFileSettings? settings;
  final Uint8List? data;
  final int? value;
  final String? error;

  const DesfireFileDump({
    required this.fileId,
    this.settings,
    this.data,
    this.value,
    this.error,
  });

  Map<String, dynamic> toJson() => {
        'fileId': fileId,
        if (settings != null) 'settings': settings!.toJson(),
        if (data != null) 'dataHex': bytesToHexSpace(data!),
        if (value != null) 'value': value,
        if (error != null) 'error': error,
      };
}

class DesfireApplicationDump {
  final Uint8List aid;
  final DesfireKeySettings? keySettings;
  final List<DesfireFileDump> files;
  final String? error;

  const DesfireApplicationDump({
    required this.aid,
    this.keySettings,
    this.files = const [],
    this.error,
  });

  String get aidHex => bytesToHex(aid).toUpperCase();

  Map<String, dynamic> toJson() => {
        'aid': aidHex,
        if (keySettings != null) 'keySettings': keySettings!.toJson(),
        'files': files.map((f) => f.toJson()).toList(),
        if (error != null) 'error': error,
      };
}

class DesfireCardDump {
  final DesfireVersionInfo version;
  final int? freeMemory;
  final DesfireKeySettings? masterKeySettings;
  final List<DesfireApplicationDump> applications;

  const DesfireCardDump({
    required this.version,
    this.freeMemory,
    this.masterKeySettings,
    this.applications = const [],
  });

  Map<String, dynamic> toJson() => {
        'version': version.toJson(),
        if (freeMemory != null) 'freeMemoryBytes': freeMemory,
        if (masterKeySettings != null)
          'masterKeySettings': masterKeySettings!.toJson(),
        'applications': applications.map((a) => a.toJson()).toList(),
      };

  /// Compact lossless representation stored in CardSave.data[0] for full slot reload.
  Map<String, dynamic> toPersistenceJson() => {
        'format': 'chameleon_desfire_v1',
        'versionRaw': bytesToHex(version.toRawBytes()),
        if (freeMemory != null) 'freeMemory': freeMemory,
        if (masterKeySettings != null)
          'masterKeySettings': [
            masterKeySettings!.settingsByte,
            masterKeySettings!.maxKeyCountByte,
          ],
        'applications': applications
            .map((a) => {
                  'aid': bytesToHex(a.aid),
                  if (a.keySettings != null)
                    'keySettings': [
                      a.keySettings!.settingsByte,
                      a.keySettings!.maxKeyCountByte,
                    ],
                  'files': a.files
                      .map((f) => {
                            'fileId': f.fileId,
                            if (f.settings != null)
                              'settings': {
                                'rawFileType': f.settings!.rawFileType,
                                'rawCommMode': f.settings!.rawCommMode,
                                'arLow': f.settings!.accessRightsLow,
                                'arHigh': f.settings!.accessRightsHigh,
                                if (f.settings!.fileSize != null)
                                  'fileSize': f.settings!.fileSize,
                              },
                            if (f.data != null) 'data': bytesToHex(f.data!),
                            if (f.value != null) 'value': f.value,
                          })
                      .toList(),
                })
            .toList(),
      };

  static DesfireCardDump? tryFromPersistenceJson(Map<String, dynamic> json) {
    if (json['format'] != 'chameleon_desfire_v1') return null;
    final verHex = json['versionRaw'] as String?;
    if (verHex == null) return null;
    final verBytes = hexToBytes(verHex);
    if (verBytes.length != 28) return null;

    DesfireKeySettings? parseKs(dynamic raw) {
      if (raw is List && raw.length >= 2) {
        return DesfireKeySettings(
          settingsByte: (raw[0] as num).toInt(),
          maxKeyCountByte: (raw[1] as num).toInt(),
        );
      }
      return null;
    }

    final apps = <DesfireApplicationDump>[];
    final rawApps = json['applications'];
    if (rawApps is List) {
      for (final item in rawApps) {
        if (item is! Map<String, dynamic>) continue;
        final aidHex = item['aid'] as String?;
        if (aidHex == null) continue;
        final aidBytes = hexToBytes(aidHex);
        if (aidBytes.length != 3) continue;
        final files = <DesfireFileDump>[];
        final rawFiles = item['files'];
        if (rawFiles is List) {
          for (final fi in rawFiles) {
            if (fi is! Map<String, dynamic>) continue;
            final fid = (fi['fileId'] as num?)?.toInt();
            if (fid == null) continue;
            DesfireFileSettings? settings;
            final rs = fi['settings'];
            if (rs is Map<String, dynamic>) {
              settings = DesfireFileSettings(
                fileId: fid,
                rawFileType: (rs['rawFileType'] as num?)?.toInt() ?? 0,
                rawCommMode: (rs['rawCommMode'] as num?)?.toInt() ?? 0,
                accessRightsLow: (rs['arLow'] as num?)?.toInt() ?? 0xEE,
                accessRightsHigh: (rs['arHigh'] as num?)?.toInt() ?? 0xEE,
                fileSize: (rs['fileSize'] as num?)?.toInt(),
              );
            }
            files.add(DesfireFileDump(
              fileId: fid,
              settings: settings,
              data: fi['data'] is String
                  ? hexToBytes(fi['data'] as String)
                  : null,
              value: (fi['value'] as num?)?.toInt(),
            ));
          }
        }
        apps.add(DesfireApplicationDump(
          aid: aidBytes,
          keySettings: parseKs(item['keySettings']),
          files: files,
        ));
      }
    }

    return DesfireCardDump(
      version: DesfireVersionInfo.fromBytes(verBytes),
      freeMemory: (json['freeMemory'] as num?)?.toInt(),
      masterKeySettings: parseKs(json['masterKeySettings']),
      applications: apps,
    );
  }
}

/// High-level MIFARE DESFire (D40 / EV1 / EV2 / EV3) ISO7816-4 wrapped reader.
class DesfireReader {
  final IsoDepSession session;

  DesfireReader(this.session);

  /// Wraps a DESFire native command in an ISO7816-4 APDU (`90 <ins> 00 00 ... 00`)
  /// and follows any `0x91 0xAF` additional frames until completion (`0x91 0x00`).
  Future<(int, Uint8List)> sendCommand(int ins, [Uint8List? data]) async {
    final responseData = BytesBuilder(copy: false);
    int currentIns = ins;
    Uint8List? currentPayload = data;
    int frameCount = 0;

    while (true) {
      final apdu = buildIsoWrappedApdu(currentIns, currentPayload);
      final resp = await session.transceiveApdu(apdu);
      if (resp.length < 2) {
        throw FormatException(
            'Truncated DESFire response (${resp.length} bytes)');
      }

      final sw1 = resp[resp.length - 2];
      final sw2 = resp[resp.length - 1];
      if (sw1 != 0x91) {
        throw FormatException(
            'Unexpected DESFire SW1=0x${sw1.toRadixString(16)} SW2=0x${sw2.toRadixString(16)}');
      }

      if (resp.length > 2) {
        responseData.add(resp.sublist(0, resp.length - 2));
      }

      if (sw2 == DesfireStatus.additionalFrame) {
        if (++frameCount > 64) {
          throw const FormatException('DESFire additional-frame limit exceeded');
        }
        currentIns = DesfireStatus.additionalFrame;
        currentPayload = null;
        continue;
      }

      return (sw2, responseData.toBytes());
    }
  }

  static Uint8List buildIsoWrappedApdu(int ins, [Uint8List? data]) {
    if (data == null || data.isEmpty) {
      return Uint8List.fromList([0x90, ins & 0xFF, 0x00, 0x00, 0x00]);
    }
    return Uint8List.fromList([
      0x90,
      ins & 0xFF,
      0x00,
      0x00,
      data.length & 0xFF,
      ...data,
      0x00,
    ]);
  }

  Future<DesfireVersionInfo> getVersion() async {
    final (status, data) = await sendCommand(0x60);
    if (status != DesfireStatus.ok) {
      throw FormatException(
          'GetVersion failed: ${DesfireStatus.describe(status)}');
    }
    return DesfireVersionInfo.fromBytes(data);
  }

  Future<int?> getFreeMemory() async {
    final (status, data) = await sendCommand(0x6E);
    if (status != DesfireStatus.ok || data.length < 3) {
      return null;
    }
    return data[0] | (data[1] << 8) | (data[2] << 16);
  }

  Future<DesfireKeySettings?> getKeySettings() async {
    final (status, data) = await sendCommand(0x45);
    if (status != DesfireStatus.ok || data.length < 2) {
      return null;
    }
    return DesfireKeySettings(
      settingsByte: data[0],
      maxKeyCountByte: data[1],
    );
  }

  Future<bool> selectApplication(Uint8List aid) async {
    if (aid.length != 3) {
      throw ArgumentError('DESFire AID must be exactly 3 bytes');
    }
    final (status, _) = await sendCommand(0x5A, aid);
    return status == DesfireStatus.ok;
  }

  Future<List<Uint8List>> getApplicationIds() async {
    final (status, data) = await sendCommand(0x6A);
    if (status != DesfireStatus.ok) {
      throw FormatException(
          'GetApplicationIDs failed: ${DesfireStatus.describe(status)}');
    }
    final aids = <Uint8List>[];
    for (int i = 0; i + 3 <= data.length; i += 3) {
      aids.add(Uint8List.fromList(data.sublist(i, i + 3)));
    }
    return aids;
  }

  Future<List<int>> getFileIds() async {
    final (status, data) = await sendCommand(0x6F);
    if (status != DesfireStatus.ok) {
      throw FormatException(
          'GetFileIDs failed: ${DesfireStatus.describe(status)}');
    }
    return data.toList();
  }

  Future<DesfireFileSettings?> getFileSettings(int fileId) async {
    final (status, data) =
        await sendCommand(0xF5, Uint8List.fromList([fileId & 0xFF]));
    if (status != DesfireStatus.ok) {
      return null;
    }
    return DesfireFileSettings.fromBytes(fileId, data);
  }

  Future<Uint8List?> readFileData(int fileId,
      {int offset = 0, int length = 0}) async {
    final payload = Uint8List.fromList([
      fileId & 0xFF,
      offset & 0xFF,
      (offset >> 8) & 0xFF,
      (offset >> 16) & 0xFF,
      length & 0xFF,
      (length >> 8) & 0xFF,
      (length >> 16) & 0xFF,
    ]);
    final (status, data) = await sendCommand(0xBD, payload);
    if (status != DesfireStatus.ok) {
      return null;
    }
    return data;
  }

  Future<int?> getValue(int fileId) async {
    final (status, data) =
        await sendCommand(0x6C, Uint8List.fromList([fileId & 0xFF]));
    if (status != DesfireStatus.ok || data.length < 4) {
      return null;
    }
    return ByteData.sublistView(data).getInt32(0, Endian.little);
  }

  Future<Uint8List?> readRecords(int fileId,
      {int offset = 0, int count = 0}) async {
    final payload = Uint8List.fromList([
      fileId & 0xFF,
      offset & 0xFF,
      (offset >> 8) & 0xFF,
      (offset >> 16) & 0xFF,
      count & 0xFF,
      (count >> 8) & 0xFF,
      (count >> 16) & 0xFF,
    ]);
    final (status, data) = await sendCommand(0xBB, payload);
    if (status != DesfireStatus.ok) {
      return null;
    }
    return data;
  }

  /// Performs a non-destructive read-only inspection of a DESFire card:
  /// version info, free memory, PICC key settings, application list, file
  /// settings, and any plain free-read files.
  Future<DesfireCardDump> scanCard({
    int maxReadBytesPerFile = 512,
    void Function(String status)? onProgress,
  }) async {
    try {
      onProgress?.call('Reading card version...');
      final version = await getVersion();

      onProgress?.call('Reading PICC settings...');
      await selectApplication(Uint8List.fromList([0x00, 0x00, 0x00]));
      final freeMem = await getFreeMemory();
      final masterSettings = await getKeySettings();

      onProgress?.call('Listing applications...');
      List<Uint8List> aids;
      try {
        aids = await getApplicationIds();
      } catch (_) {
        aids = const [];
      }

      final apps = <DesfireApplicationDump>[];
      for (final aid in aids) {
        final aidLabel = bytesToHex(aid).toUpperCase();
        onProgress?.call('Inspecting application $aidLabel...');
        final selected = await selectApplication(aid);
        if (!selected) {
          apps.add(DesfireApplicationDump(
            aid: aid,
            error: 'Could not select application',
          ));
          continue;
        }

        final appKeySettings = await getKeySettings();
        List<int> fileIds;
        try {
          fileIds = await getFileIds();
        } catch (e) {
          apps.add(DesfireApplicationDump(
            aid: aid,
            keySettings: appKeySettings,
            error: e.toString(),
          ));
          continue;
        }

        final files = <DesfireFileDump>[];
        for (final fileId in fileIds) {
          final settings = await getFileSettings(fileId);
          Uint8List? data;
          int? value;
          String? error;

          if (settings != null &&
              settings.isFreeRead &&
              settings.commMode == DesfireCommMode.plain) {
            try {
              if (settings.fileType == DesfireFileType.standardData ||
                  settings.fileType == DesfireFileType.backupData) {
                final len = settings.fileSize == null
                    ? maxReadBytesPerFile
                    : settings.fileSize!.clamp(0, maxReadBytesPerFile);
                if (len > 0) {
                  data = await readFileData(fileId, offset: 0, length: len);
                }
              } else if (settings.fileType == DesfireFileType.valueFile) {
                value = await getValue(fileId);
              } else if (settings.fileType == DesfireFileType.linearRecord ||
                  settings.fileType == DesfireFileType.cyclicRecord) {
                if ((settings.currentRecords ?? 0) > 0) {
                  data = await readRecords(fileId, offset: 0, count: 0);
                }
              }
            } catch (e) {
              error = e.toString();
            }
          }

          files.add(DesfireFileDump(
            fileId: fileId,
            settings: settings,
            data: data,
            value: value,
            error: error,
          ));
        }

        apps.add(DesfireApplicationDump(
          aid: aid,
          keySettings: appKeySettings,
          files: files,
        ));
      }

      return DesfireCardDump(
        version: version,
        freeMemory: freeMem,
        masterKeySettings: masterSettings,
        applications: apps,
      );
    } finally {
      await session.close();
    }
  }
}

/// Uploads a scanned [DesfireCardDump] into the ChameleonUltra's on-chip
/// `TAG_TYPE_DESFIRE` emulator slot (`1300`).
Future<void> uploadDesfireDumpToSlot(
  ChameleonCommunicator communicator,
  int slot,
  DesfireCardDump dump, {
  String? slotName,
}) async {
  await communicator.setReaderDeviceMode(false);
  await communicator.enableSlot(slot, TagFrequency.hf, true);
  await communicator.activateSlot(slot);
  await communicator.setSlotType(slot, TagType.desfire);
  await communicator.setDefaultDataToSlot(slot, TagType.desfire);

  // Set 7-byte UID + 106 kbps DESFire ATS
  await communicator.setMf1AntiCollision(CardData(
    uid: dump.version.uid,
    atqa: Uint8List.fromList([0x44, 0x03]),
    sak: 0x20,
    ats: Uint8List.fromList([0x06, 0x75, 0x00, 0x81, 0x02, 0x80]),
  ));

  await communicator.desfireSetVersion(dump.version.toRawBytes());
  await communicator.desfireClearData(
    ks0: dump.masterKeySettings?.settingsByte ?? 0x0F,
    ks1: dump.masterKeySettings?.maxKeyCountByte ?? 0x81,
  );

  for (final app in dump.applications.take(8)) {
    await communicator.desfireAddApp(
      app.aid,
      ks0: app.keySettings?.settingsByte ?? 0x0F,
      ks1: app.keySettings?.maxKeyCountByte ?? 0x81,
    );
    for (final file in app.files) {
      final s = file.settings;
      await communicator.desfireAddFile(
        app.aid,
        file.fileId,
        s?.rawFileType ?? 0x00,
        s?.rawCommMode ?? 0x00,
        s?.accessRightsLow ?? 0xEE,
        s?.accessRightsHigh ?? 0xEE,
        value: file.value ?? 0,
        data: file.data,
      );
    }
  }

  if (slotName != null && slotName.isNotEmpty) {
    await communicator.setSlotTagName(slot, slotName, TagFrequency.hf);
  }
  await communicator.saveSlotData();
}

import 'dart:typed_data';

import 'package:chameleonultragui/bridge/chameleon.dart';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/desfire/desfire.dart';
import 'package:chameleonultragui/helpers/general.dart';

enum MifarePlusSecurityLevel {
  sl0('SL0 (Unpersonalized)'),
  sl1('SL1 (Classic Compatible)'),
  sl2('SL2 (AES + Classic)'),
  sl3('SL3 (Full AES ISO14443-4)'),
  unknown('Unknown');

  final String label;
  const MifarePlusSecurityLevel(this.label);
}

class MifarePlusCardInfo {
  final Uint8List uid;
  final Uint8List atqa;
  final int sak;
  final Uint8List ats;
  final String variant;
  final String memorySize;
  final MifarePlusSecurityLevel securityLevel;
  final bool supportsIsoDep;
  final bool sl3AuthResponsive;
  final DesfireVersionInfo? versionInfo;
  final String notes;

  const MifarePlusCardInfo({
    required this.uid,
    required this.atqa,
    required this.sak,
    required this.ats,
    required this.variant,
    required this.memorySize,
    required this.securityLevel,
    required this.supportsIsoDep,
    required this.sl3AuthResponsive,
    this.versionInfo,
    this.notes = '',
  });

  Map<String, dynamic> toJson() => {
        'uid': bytesToHexSpace(uid),
        'atqa': bytesToHexSpace(atqa),
        'sak': '0x${sak.toRadixString(16).padLeft(2, '0').toUpperCase()}',
        'ats': bytesToHexSpace(ats),
        'variant': variant,
        'memorySize': memorySize,
        'securityLevel': securityLevel.label,
        'supportsIsoDep': supportsIsoDep,
        'sl3AuthResponsive': sl3AuthResponsive,
        if (versionInfo != null) 'version': versionInfo!.toJson(),
        if (notes.isNotEmpty) 'notes': notes,
      };
}

/// Classifies and inspects NXP MIFARE Plus (S / X / SE / EV1 / EV2) cards
/// using ISO14443-A anti-collision data, ATS historical bytes (AN10833),
/// EV1/EV2 `GetVersion`, and SL3 ISO14443-4 probing.
class MifarePlusReader {
  final IsoDepSession session;

  MifarePlusReader(this.session);

  /// Classifies MIFARE Plus variant, size, and security level from anti-collision
  /// bytes, optional EV1/EV2 GetVersion, and SL3 responsiveness.
  static MifarePlusCardInfo classify(
    CardData antiColl, {
    DesfireVersionInfo? versionInfo,
    bool sl3AuthResponsive = false,
  }) {
    final sak = antiColl.sak;
    final atqa = antiColl.atqa;
    final ats = antiColl.ats;
    final supportsIsoDep = (sak & 0x20) != 0;

    // Decode memory size from EV1/EV2 GetVersion first, then SAK/ATQA.
    String memorySize = 'Unknown';
    if (versionInfo != null) {
      memorySize = versionInfo.storageDescription;
    } else if (sak == 0x18 || sak == 0x11) {
      memorySize = '4 KB';
    } else if (sak == 0x08 || sak == 0x10) {
      memorySize = '2 KB';
    } else if (atqa.length == 2) {
      final low = atqa[1];
      if (low == 0x02 || low == 0x42) {
        memorySize = '4 KB';
      } else if (low == 0x04 || low == 0x44) {
        memorySize = '2 KB';
      }
    }

    // Parse NXP ATS historical bytes (C1 05 2F 2F ...) per AN10833.
    String variant = 'MIFARE Plus';
    String notes = '';
    if (versionInfo != null &&
        versionInfo.hwVendor == 0x04 &&
        versionInfo.hwType == 0x02) {
      if (versionInfo.hwMajor >= 0x20 || versionInfo.hwMajor == 0x02) {
        variant = 'MIFARE Plus EV2';
      } else {
        variant = 'MIFARE Plus EV1';
      }
    } else if (_containsSubsequence(ats, const [0xC1, 0x05, 0x2F, 0x2F])) {
      final idx = _indexOfSubsequence(ats, const [0xC1, 0x05, 0x2F, 0x2F]);
      if (idx >= 0 && idx + 6 <= ats.length) {
        final b4 = ats[idx + 4];
        final b5 = ats[idx + 5];
        if (b4 == 0x00 && b5 == 0x35) {
          variant = 'MIFARE Plus S';
        } else if (b4 == 0x00 && b5 == 0x36) {
          variant = 'MIFARE Plus X';
        } else if (b4 == 0x01 && b5 == 0xBC) {
          variant = 'MIFARE Plus SE';
        } else {
          variant = 'MIFARE Plus (NXP ATS)';
        }
      } else {
        variant = 'MIFARE Plus (NXP ATS)';
      }
    } else if (sak == 0x20 && sl3AuthResponsive) {
      variant = 'MIFARE Plus (SL3)';
    }

    // Security level determination.
    MifarePlusSecurityLevel sl;
    if (sak == 0x08 || sak == 0x18) {
      sl = MifarePlusSecurityLevel.sl1;
      notes = 'Compatible with MIFARE Classic Crypto1 reader workflow.';
    } else if (sak == 0x10 || sak == 0x11) {
      sl = MifarePlusSecurityLevel.sl2;
      notes = 'Uses AES authentication followed by Crypto1 stream cipher.';
    } else if (sak == 0x20) {
      if (sl3AuthResponsive) {
        sl = MifarePlusSecurityLevel.sl3;
        notes = 'Responded to ISO14443-4 FirstAuthenticate (0x70) challenge.';
      } else {
        sl = MifarePlusSecurityLevel.sl0;
        notes =
            'ISO14443-4 active (SAK 0x20), did not return SL3 FirstAuthenticate challenge.';
      }
    } else {
      sl = MifarePlusSecurityLevel.unknown;
    }

    return MifarePlusCardInfo(
      uid: antiColl.uid,
      atqa: atqa,
      sak: sak,
      ats: ats,
      variant: variant,
      memorySize: memorySize,
      securityLevel: sl,
      supportsIsoDep: supportsIsoDep,
      sl3AuthResponsive: sl3AuthResponsive,
      versionInfo: versionInfo,
      notes: notes,
    );
  }

  /// Probes an ISO14443-4 MIFARE Plus card for EV1/EV2 `GetVersion` and SL3
  /// `FirstAuthenticate` (0x70) readiness, then resets auth state cleanly.
  Future<MifarePlusCardInfo> inspectCard(
    CardData antiColl, {
    void Function(String status)? onProgress,
  }) async {
    DesfireVersionInfo? versionInfo;
    bool sl3Responsive = false;

    if ((antiColl.sak & 0x20) != 0) {
      try {
        onProgress?.call('Querying GetVersion (EV1/EV2)...');
        try {
          final dfReader = DesfireReader(session);
          versionInfo = await dfReader.getVersion();
        } catch (_) {
          // MIFARE Plus S/X/SE do not implement GetVersion; continue.
        }

        onProgress?.call('Probing SL3 FirstAuthenticate (0x70)...');
        try {
          // MIFARE Plus SL3 FirstAuthenticate (0x70) targeting Sector 0 Key A (0x4000), LenCap=0.
          final resp = await session.transceiveApdu(
              Uint8List.fromList([0x70, 0x00, 0x40, 0x00]));
          // Expect 0x90 + 16-byte encrypted RndB on SL3 cards.
          if (resp.length == 17 && resp[0] == 0x90) {
            sl3Responsive = true;
            // Send ResetAuth (0x78) so card leaves partial auth state cleanly.
            try {
              await session.transceiveApdu(Uint8List.fromList([0x78]));
            } catch (_) {}
          }
        } catch (_) {}
      } finally {
        await session.close();
      }
    }

    return classify(
      antiColl,
      versionInfo: versionInfo,
      sl3AuthResponsive: sl3Responsive,
    );
  }

  static bool _containsSubsequence(Uint8List haystack, List<int> needle) =>
      _indexOfSubsequence(haystack, needle) >= 0;

  static int _indexOfSubsequence(Uint8List haystack, List<int> needle) {
    if (needle.isEmpty || haystack.length < needle.length) return -1;
    for (int i = 0; i <= haystack.length - needle.length; i++) {
      bool match = true;
      for (int j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (match) return i;
    }
    return -1;
  }
}

/// Uploads a scanned MIFARE Plus card profile to an HF emulation slot.
Future<void> uploadMifarePlusToSlot(
  ChameleonCommunicator communicator,
  int slot,
  MifarePlusCardInfo info, {
  String? slotName,
  Uint8List? defaultAesKey,
}) async {
  await communicator.setReaderDeviceMode(false);
  await communicator.enableSlot(slot, TagFrequency.hf, true);
  await communicator.activateSlot(slot);
  await communicator.setSlotType(slot, TagType.mifarePlus);
  await communicator.setDefaultDataToSlot(slot, TagType.mifarePlus);

  await communicator.setMf1AntiCollision(CardData(
    uid: info.uid,
    atqa: info.atqa,
    sak: info.sak,
    ats: info.ats,
  ));

  if (info.versionInfo != null) {
    final verBytes = info.versionInfo!.toRawBytes();
    if (verBytes.length == 28) {
      final sl = switch (info.securityLevel) {
        MifarePlusSecurityLevel.sl0 => 0,
        MifarePlusSecurityLevel.sl1 => 1,
        MifarePlusSecurityLevel.sl2 => 2,
        MifarePlusSecurityLevel.sl3 => 3,
        MifarePlusSecurityLevel.unknown => 3,
      };
      await communicator.mfPlusSetConfig(verBytes, sl, 128);
    }
  }

  if (defaultAesKey != null && defaultAesKey.length == 16) {
    await communicator.mfPlusSetKey(0xFFFF, defaultAesKey);
  }

  if (slotName != null && slotName.isNotEmpty) {
    await communicator.setSlotTagName(slot, slotName, TagFrequency.hf);
  }
  await communicator.saveSlotData();
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:chameleonultragui/bridge/chameleon.dart';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/desfire/desfire.dart';
import 'package:chameleonultragui/helpers/general.dart';
import 'package:chameleonultragui/helpers/hf14a4_slot.dart';
import 'package:chameleonultragui/helpers/mifare_classic/general.dart';
import 'package:chameleonultragui/helpers/mifare_ultralight/general.dart';
import 'package:chameleonultragui/helpers/slot_dump.dart';
import 'package:chameleonultragui/sharedprefsprovider.dart';

/// Backup representation of one ChameleonUltra/Lite slot (both HF and LF).
class SlotBackupEntry {
  final int slot;
  final bool hfEnabled;
  final bool lfEnabled;
  final CardSave? hfCard;
  final CardSave? lfCard;

  const SlotBackupEntry({
    required this.slot,
    required this.hfEnabled,
    required this.lfEnabled,
    this.hfCard,
    this.lfCard,
  });

  Map<String, dynamic> toJson() => {
        'slot': slot,
        'hfEnabled': hfEnabled,
        'lfEnabled': lfEnabled,
        if (hfCard != null) 'hfCard': jsonDecode(hfCard!.toJson()),
        if (lfCard != null) 'lfCard': jsonDecode(lfCard!.toJson()),
      };

  factory SlotBackupEntry.fromJson(Map<String, dynamic> json) {
    return SlotBackupEntry(
      slot: (json['slot'] as num).toInt(),
      hfEnabled: json['hfEnabled'] == true,
      lfEnabled: json['lfEnabled'] == true,
      hfCard: json['hfCard'] is Map<String, dynamic>
          ? CardSave.fromJson(jsonEncode(json['hfCard']))
          : null,
      lfCard: json['lfCard'] is Map<String, dynamic>
          ? CardSave.fromJson(jsonEncode(json['lfCard']))
          : null,
    );
  }
}

/// Complete 8-slot backup image of a ChameleonUltra / ChameleonLite device.
class DeviceSlotBackup {
  static const String formatId = 'chameleon_device_slots_v1';

  final int activeSlot;
  final String exportedAt;
  final List<SlotBackupEntry> slots;

  const DeviceSlotBackup({
    required this.activeSlot,
    required this.exportedAt,
    required this.slots,
  });

  Map<String, dynamic> toJson() => {
        'format': formatId,
        'activeSlot': activeSlot,
        'exportedAt': exportedAt,
        'slots': slots.map((s) => s.toJson()).toList(),
      };

  String toJsonString() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory DeviceSlotBackup.fromJson(Map<String, dynamic> json) {
    if (json['format'] != formatId) {
      throw const FormatException('Unrecognized Chameleon slot backup format');
    }
    final rawSlots = json['slots'];
    if (rawSlots is! List) {
      throw const FormatException('Missing slots list in backup file');
    }
    return DeviceSlotBackup(
      activeSlot: ((json['activeSlot'] as num?)?.toInt() ?? 0).clamp(0, 7),
      exportedAt: (json['exportedAt'] as String?) ?? '',
      slots: rawSlots
          .whereType<Map<String, dynamic>>()
          .map(SlotBackupEntry.fromJson)
          .toList(),
    );
  }

  factory DeviceSlotBackup.fromJsonString(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid JSON backup file');
    }
    return DeviceSlotBackup.fromJson(decoded);
  }
}

Future<CardSave?> _readLfSlot(
    ChameleonCommunicator comm, TagType lfType, String name) async {
  if (lfType == TagType.unknown) return null;
  String? uid;
  if (isEM410X(lfType)) {
    uid = bytesToHexSpace(await comm.getEM410XEmulatorID());
  } else if (lfType == TagType.hidProx) {
    uid = (await comm.getHIDProxEmulatorID()).toString();
  } else if (lfType == TagType.viking) {
    uid = (await comm.getVikingEmulatorID()).toString();
  } else if (lfType == TagType.jablotron) {
    uid = (await comm.getJablotronEmulatorID()).toString();
  } else if (lfType == TagType.pac) {
    uid = (await comm.getPacEmulatorID()).toString();
  } else if (lfType == TagType.ioProx) {
    uid = (await comm.getIoProxEmulatorID()).toString();
  } else if (lfType == TagType.idteck) {
    uid = (await comm.getIdteckEmulatorID()).toString();
  } else if (lfType == TagType.paradox) {
    uid = (await comm.getParadoxEmulatorID()).toString();
  } else if (lfType == TagType.indala) {
    uid = (await comm.getIndalaEmulatorID()).toString();
  } else if (lfType == TagType.pyramid) {
    uid = (await comm.getPyramidEmulatorID()).toString();
  } else if (lfType == TagType.fdxb) {
    uid = (await comm.getFdxBEmulatorID()).toString();
  } else if (lfType == TagType.awid) {
    uid = (await comm.getAwidEmulatorID()).toString();
  } else if (lfType == TagType.securakey) {
    uid = (await comm.getSecuraKeyEmulatorID()).toString();
  } else if (lfType == TagType.gallagher) {
    uid = (await comm.getGallagherEmulatorID()).toString();
  } else if (lfType == TagType.presco) {
    uid = (await comm.getPrescoEmulatorID()).toString();
  } else if (lfType == TagType.visa2000) {
    uid = (await comm.getVisa2000EmulatorID()).toString();
  } else if (lfType == TagType.noralsy) {
    uid = (await comm.getNoralsyEmulatorID()).toString();
  } else if (lfType == TagType.keri) {
    uid = (await comm.getKeriEmulatorID()).toString();
  } else if (lfType == TagType.nexwatch) {
    uid = (await comm.getNexWatchEmulatorID()).toString();
  }
  if (uid == null) return null;
  return CardSave(uid: uid, name: name, tag: lfType);
}

Future<CardSave?> _readHfSlot(
    ChameleonCommunicator comm, TagType hfType, String name) async {
  if (hfType == TagType.unknown) return null;
  if (hfType == TagType.hf14a4 ||
      hfType == TagType.desfire ||
      hfType == TagType.mifarePlus ||
      hfType == TagType.st25ta ||
      hfType == TagType.seos) {
    final card = await readHf14a4SlotIdentity(comm, name);
    card.tag = hfType;
    if (hfType == TagType.st25ta) {
      try {
        final ndef = await comm.st25taGetNdef();
        if (ndef.$1.isNotEmpty) card.data = [ndef.$1];
      } catch (_) {}
    } else if (hfType == TagType.mifarePlus) {
      try {
        final cfg = await comm.mfPlusGetConfig();
        final totalBlocks = cfg.$3.clamp(0, 128);
        final blocks = <Uint8List>[];
        for (int off = 0; off < totalBlocks; off += 16) {
          final cnt = (totalBlocks - off) > 16 ? 16 : (totalBlocks - off);
          final raw = await comm.mfPlusGetBlocks(off, cnt);
          for (int b = 0; b + 16 <= raw.length; b += 16) {
            blocks.add(Uint8List.fromList(raw.sublist(b, b + 16)));
          }
        }
        if (blocks.isNotEmpty) card.data = blocks;
      } catch (_) {}
    }
    return card;
  }
  return readHfDumpFromSlot(comm, name, hfType);
}

/// Reads all 8 HF + LF slots from the connected device into a [DeviceSlotBackup].
Future<DeviceSlotBackup> backupAllSlotsFromDevice(
  ChameleonCommunicator comm, {
  void Function(int currentSlot, int totalSlots, String status)? onProgress,
}) async {
  final originalSlot = await comm.getActiveSlot();
  final slotTypes = await comm.getSlotTagTypes();
  final enabledSlots = await comm.getEnabledSlots();
  final slotNames = await comm.getSlotTagNames();

  final entries = <SlotBackupEntry>[];
  try {
    for (int i = 0; i < 8; i++) {
      onProgress?.call(i + 1, 8, 'Backing up Slot ${i + 1}...');
      await comm.activateSlot(i);
      CardSave? hfCard;
      CardSave? lfCard;
      if (slotTypes[i].hf != TagType.unknown) {
        try {
          hfCard = await _readHfSlot(comm, slotTypes[i].hf, slotNames[i].hf);
        } catch (_) {}
      }
      if (slotTypes[i].lf != TagType.unknown) {
        try {
          lfCard = await _readLfSlot(comm, slotTypes[i].lf, slotNames[i].lf);
        } catch (_) {}
      }
      entries.add(SlotBackupEntry(
        slot: i,
        hfEnabled: enabledSlots[i].hf,
        lfEnabled: enabledSlots[i].lf,
        hfCard: hfCard,
        lfCard: lfCard,
      ));
    }
  } finally {
    await comm.activateSlot(originalSlot);
  }

  return DeviceSlotBackup(
    activeSlot: originalSlot,
    exportedAt: DateTime.now().toUtc().toIso8601String(),
    slots: entries,
  );
}

Future<void> _restoreLfCard(
    ChameleonCommunicator comm, int slot, CardSave card) async {
  final slotTagType = card.tag == TagType.em410XElectra
      ? TagType.em410XElectra
      : (isEM410X(card.tag) ? TagType.em410X : card.tag);
  await comm.setSlotType(slot, slotTagType);
  await comm.setDefaultDataToSlot(slot, slotTagType);

  if (isEM410X(card.tag)) {
    await comm.setEM410XEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.hidProx) {
    await comm.setHIDProxEmulatorID(
        hexToBytes(HIDCard.fromUID(card.uid).toString()));
  } else if (card.tag == TagType.viking) {
    await comm.setVikingEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.jablotron) {
    await comm.setJablotronEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.pac) {
    await comm.setPacEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.ioProx) {
    await comm.setIoProxEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.idteck) {
    await comm.setIdteckEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.paradox) {
    await comm.setParadoxEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.indala) {
    await comm.setIndalaEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.pyramid) {
    await comm.setPyramidEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.fdxb) {
    await comm.setFdxBEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.awid) {
    await comm.setAwidEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.securakey) {
    await comm.setSecuraKeyEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.gallagher) {
    await comm.setGallagherEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.presco) {
    await comm.setPrescoEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.visa2000) {
    await comm.setVisa2000EmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.noralsy) {
    await comm.setNoralsyEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.keri) {
    await comm.setKeriEmulatorID(hexToBytes(card.uid));
  } else if (card.tag == TagType.nexwatch) {
    await comm.setNexWatchEmulatorID(hexToBytes(card.uid));
  }
  if (card.name.isNotEmpty) {
    await comm.setSlotTagName(slot, card.name, TagFrequency.lf);
  }
}

Future<void> _restoreHfCard(
    ChameleonCommunicator comm, int slot, CardSave card) async {
  if (card.tag == TagType.desfire && card.data.isNotEmpty) {
    try {
      final decoded = jsonDecode(utf8.decode(card.data.first));
      if (decoded is Map<String, dynamic>) {
        final dump = DesfireCardDump.tryFromPersistenceJson(decoded);
        if (dump != null) {
          await uploadDesfireDumpToSlot(comm, slot, dump, slotName: card.name);
          return;
        }
      }
    } catch (_) {}
  }

  await comm.setSlotType(slot, card.tag);
  await comm.setDefaultDataToSlot(slot, card.tag);

  if (isMifareClassic(card.tag)) {
    await comm.setMf1AntiCollision(CardData(
      uid: hexToBytes(card.uid),
      atqa: card.atqa,
      sak: card.sak,
      ats: card.ats,
    ));
    if (card.data.isNotEmpty) {
      await writeHfDumpToSlot(comm, slot, card.tag, card.data);
    }
  } else if (isMifareUltralight(card.tag)) {
    await comm.setMf1AntiCollision(CardData(
      uid: hexToBytes(card.uid),
      atqa: card.atqa,
      sak: card.sak,
      ats: card.ats,
    ));
    if (card.data.isNotEmpty) {
      await writeHfDumpToSlot(comm, slot, card.tag, card.data);
    }
    if (card.extraData.ultralightVersion.isNotEmpty) {
      await comm.mf0EmulatorSetVersionData(card.extraData.ultralightVersion);
    }
    if (card.extraData.ultralightSignature.isNotEmpty) {
      await comm
          .mf0EmulatorSetSignatureData(card.extraData.ultralightSignature);
    }
  } else if (card.tag == TagType.hf14a4 ||
      card.tag == TagType.desfire ||
      card.tag == TagType.mifarePlus ||
      card.tag == TagType.st25ta ||
      card.tag == TagType.seos) {
    await writeHf14a4SlotIdentity(comm, card);
    if (card.tag == TagType.st25ta && card.data.isNotEmpty) {
      final ndefBytes = Uint8List.fromList(card.data.expand((e) => e).toList());
      await comm.st25taSetNdef(ndefBytes);
    } else if (card.tag == TagType.mifarePlus && card.data.isNotEmpty) {
      final maxBlocks = card.data.length.clamp(0, 128);
      int idx = 0;
      while (idx < maxBlocks) {
        if (card.data[idx].length != 16) {
          idx++;
          continue;
        }
        final start = idx;
        final chunk = <int>[];
        int count = 0;
        while (idx < maxBlocks && count < 16 && card.data[idx].length == 16) {
          chunk.addAll(card.data[idx]);
          idx++;
          count++;
        }
        if (count > 0) {
          await comm.mfPlusSetBlocks(start, count, Uint8List.fromList(chunk));
        }
      }
    }
  }
  if (card.name.isNotEmpty) {
    await comm.setSlotTagName(slot, card.name, TagFrequency.hf);
  }
}

/// Restores a [DeviceSlotBackup] onto the connected ChameleonUltra/Lite.
Future<void> restoreAllSlotsToDevice(
  ChameleonCommunicator comm,
  DeviceSlotBackup backup, {
  void Function(int currentSlot, int totalSlots, String status)? onProgress,
}) async {
  await comm.setReaderDeviceMode(false);
  for (final entry in backup.slots) {
    if (entry.slot < 0 || entry.slot >= 8) continue;
    onProgress?.call(
        entry.slot + 1, backup.slots.length, 'Restoring Slot ${entry.slot + 1}...');
    await comm.activateSlot(entry.slot);

    if (entry.hfCard != null && entry.hfCard!.tag != TagType.unknown) {
      await comm.enableSlot(entry.slot, TagFrequency.hf, true);
      await _restoreHfCard(comm, entry.slot, entry.hfCard!);
    }
    await comm.enableSlot(entry.slot, TagFrequency.hf, entry.hfEnabled);

    if (entry.lfCard != null && entry.lfCard!.tag != TagType.unknown) {
      await comm.enableSlot(entry.slot, TagFrequency.lf, true);
      await _restoreLfCard(comm, entry.slot, entry.lfCard!);
    }
    await comm.enableSlot(entry.slot, TagFrequency.lf, entry.lfEnabled);
    await comm.saveSlotData();
  }
  await comm.activateSlot(backup.activeSlot.clamp(0, 7));
}

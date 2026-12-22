import 'dart:convert';

import 'package:chameleonultragui/gui/menu/dialogs/card/edit.dart';
import 'package:chameleonultragui/gui/menu/dialogs/dictionary/export.dart';
import 'package:chameleonultragui/gui/menu/pages/dump_editor.dart';
import 'package:chameleonultragui/helpers/card_save_converters.dart';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/desfire/desfire.dart';
import 'package:chameleonultragui/helpers/mifare_classic/general.dart';
import 'package:chameleonultragui/helpers/mifare_ultralight/general.dart';
import 'package:chameleonultragui/helpers/ndef.dart';
import 'package:chameleonultragui/helpers/type4/type4_ndef.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:chameleonultragui/helpers/general.dart';
import 'package:chameleonultragui/sharedprefsprovider.dart';
import 'package:provider/provider.dart';
import 'package:chameleonultragui/main.dart';
import 'package:flutter/services.dart';
import 'package:chameleonultragui/gui/menu/dialogs/confirm_delete.dart';
import 'package:uuid/uuid.dart';

// Localizations
import 'package:chameleonultragui/generated/i18n/app_localizations.dart';

class CardViewMenu extends StatefulWidget {
  final CardSave tagSave;
  final Future<void> Function(CardSave card) onMove;

  const CardViewMenu({
    super.key,
    required this.tagSave,
    required this.onMove,
  });

  @override
  CardViewMenuState createState() => CardViewMenuState();
}

class CardViewMenuState extends State<CardViewMenu> {
  late CardSave currentSavedCard;
  String uid = '';

  @override
  void initState() {
    super.initState();
    currentSavedCard = widget.tagSave;
    if (chameleonTagToFrequency(currentSavedCard.tag) == TagFrequency.lf) {
      LFCard card =
          getLFCardFromUID(currentSavedCard.tag, currentSavedCard.uid);
      uid = card.toViewableString();
    } else {
      uid = currentSavedCard.uid;
    }
  }

  void _refreshCardData() {
    var appState = context.read<ChameleonGUIState>();
    var cards = appState.sharedPreferencesProvider.getCards();
    var updatedCard = cards.firstWhere(
      (card) => card.id == widget.tagSave.id,
      orElse: () => widget.tagSave,
    );

    if (chameleonTagToFrequency(updatedCard.tag) == TagFrequency.lf) {
      LFCard card = getLFCardFromUID(updatedCard.tag, updatedCard.uid);
      uid = card.toViewableString();
    } else {
      uid = updatedCard.uid;
    }

    setState(() {
      currentSavedCard = updatedCard;
    });
  }

  String _formatPageNumber(int page) {
    return page.toString().padLeft(3, '0');
  }

  String _pageLabel(int page) {
    if (page == 0) return 'UID / Manufacturer';
    if (page == 1) return 'UID';
    if (page == 2) return 'BCC / Static Lock Bytes';
    if (page == 3) return 'CC';

    final int pwdPage = mfUltralightGetPasswordPage(currentSavedCard.tag);
    if (pwdPage > 1) {
      if (page == pwdPage - 2) return 'Config Page 1';
      if (page == pwdPage - 1) return 'Config Page 2';
      if (page == pwdPage) return 'Password';
      if (page == pwdPage + 1) return 'PACK';
    }

    return '';
  }

  List<NdefRecord> _decodeNdefRecords() {
    if (currentSavedCard.data.isEmpty) return const [];
    try {
      if (currentSavedCard.tag == TagType.st25ta) {
        final raw = Uint8List.fromList(
            currentSavedCard.data.expand((e) => e).toList());
        if (raw.isEmpty) return const [];
        return NdefCodec.decodeMessage(raw);
      }
      final container =
          NdefContainer.detect(currentSavedCard.tag, currentSavedCard.data);
      if (container == null || container.message.isEmpty) return const [];
      return NdefCodec.decodeMessage(container.message);
    } catch (_) {
      return const [];
    }
  }

  String _ndefKindLabel(NdefRecord record) {
    switch (record.kind) {
      case NdefRecordKind.text:
        return 'Text (${record.textLanguage})';
      case NdefRecordKind.uri:
        return 'URI';
      case NdefRecordKind.mime:
        return 'MIME (${record.typeName})';
      case NdefRecordKind.external:
        return 'External (${record.typeName})';
      case NdefRecordKind.raw:
        return record.typeName.isEmpty
            ? 'Raw (TNF ${record.tnf})'
            : 'Raw (${record.typeName})';
    }
  }

  Widget _buildNdefCard(AppLocalizations localizations) {
    final records = _decodeNdefRecords();
    if (records.isEmpty) {
      return const SizedBox.shrink();
    }

    SdmUrlInspection? sdm;
    for (final rec in records) {
      if (rec.kind == NdefRecordKind.uri) {
        sdm ??= SdmUrlInspection.inspectUri(rec.displayValue);
      }
    }

    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'NDEF',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            for (int i = 0; i < records.length; i++) ...[
              if (i > 0) const Divider(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _ndefKindLabel(records[i]),
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                        const SizedBox(height: 2),
                        SelectableText(records[i].displayValue),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: localizations.copy_field('NDEF'),
                    onPressed: () async {
                      await Clipboard.setData(
                          ClipboardData(text: records[i].displayValue));
                    },
                    icon: const Icon(Icons.copy),
                  ),
                ],
              ),
            ],
            if (sdm != null && sdm.hasSdmParameters) ...[
              const Divider(height: 14),
              const Text(
                'NTAG 424 DNA SDM / SUN Parameters',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
              ),
              const SizedBox(height: 4),
              for (final entry in sdm.detectedParams.entries)
                SelectableText(
                  '${entry.key}: ${entry.value}',
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDesfireSummaryCard() {
    if (currentSavedCard.tag != TagType.desfire ||
        currentSavedCard.data.isEmpty) {
      return const SizedBox.shrink();
    }
    DesfireCardDump? dump;
    try {
      final decoded = jsonDecode(utf8.decode(currentSavedCard.data.first));
      if (decoded is Map<String, dynamic>) {
        dump = DesfireCardDump.tryFromPersistenceJson(decoded);
      }
    } catch (_) {}
    if (dump == null) return const SizedBox.shrink();

    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'DESFire Dump',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy DESFire JSON',
                  icon: const Icon(Icons.copy),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(
                      text: const JsonEncoder.withIndent('  ')
                          .convert(dump!.toJson()),
                    ));
                  },
                ),
              ],
            ),
            Text(
                '${dump.version.productName} (${dump.version.storageDescription})'),
            if (dump.freeMemory != null)
              Text('Free memory: ${dump.freeMemory} B'),
            Text('Applications: ${dump.applications.length}'),
            const SizedBox(height: 4),
            for (final app in dump.applications)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: SelectableText(
                  'AID ${app.aidHex} — ${app.files.length} file(s)',
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMifarePlusSummaryCard() {
    if (currentSavedCard.tag != TagType.mifarePlus ||
        currentSavedCard.data.isEmpty) {
      return const SizedBox.shrink();
    }
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'MIFARE Plus Blocks (${currentSavedCard.data.length})',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (int i = 0; i < currentSavedCard.data.length; i++)
                      SelectableText(
                        'Block ${i.toString().padLeft(3, '0')}: ${bytesToHexSpace(currentSavedCard.data[i])}',
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 12),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUltralightHexDump() {
    if (currentSavedCard.data.isEmpty) {
      return const SizedBox.shrink();
    }

    final List<Widget> lines = [];
    for (int i = 0; i < currentSavedCard.data.length; i++) {
      final Uint8List pageData = currentSavedCard.data[i];
      final String hex =
          pageData.isEmpty ? '-- -- -- --' : bytesToHexSpace(pageData);
      final String label = _pageLabel(i);
      lines.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: SelectableText(
            label.isEmpty
                ? 'Page ${_formatPageNumber(i)}: $hex'
                : 'Page ${_formatPageNumber(i)}: $hex    [$label]',
            style: const TextStyle(fontFamily: 'monospace'),
          ),
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Hex dump',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: lines,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    var localizations = AppLocalizations.of(context)!;
    var appState = context.watch<ChameleonGUIState>();
    final ioProxCard = currentSavedCard.tag == TagType.ioProx &&
            hexToBytes(currentSavedCard.uid).length >= 4
        ? IoProxCard.fromUID(currentSavedCard.uid)
        : null;

    return AlertDialog(
      title: Text(currentSavedCard.name,
          maxLines: 3, overflow: TextOverflow.ellipsis),
      content: SingleChildScrollView(
          child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  "${localizations.uid}: ${ioProxCard == null ? uid : currentSavedCard.uid}",
                  softWrap: true,
                  overflow: TextOverflow.visible,
                ),
              ),
              IconButton(
                tooltip: localizations.copy_field(localizations.uid),
                onPressed: () async {
                  ClipboardData data =
                      ClipboardData(text: currentSavedCard.uid);
                  await Clipboard.setData(data);
                },
                icon: const Icon(Icons.copy),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  "${localizations.tag_type}: ${chameleonTagToString(currentSavedCard.tag, localizations)}",
                  softWrap: true,
                  overflow: TextOverflow.visible,
                ),
              ),
              IconButton(
                tooltip: localizations.copy_field(localizations.tag_type),
                onPressed: () async {
                  ClipboardData data = ClipboardData(
                      text: chameleonTagToString(
                          currentSavedCard.tag, localizations));
                  await Clipboard.setData(data);
                },
                icon: const Icon(Icons.copy),
              ),
            ],
          ),
          if (ioProxCard != null)
            for (final field in [
              (localizations.version, ioProxCard.version),
              (localizations.facility_code, ioProxCard.facilityCode),
              (localizations.card_number, ioProxCard.cardNumber),
            ])
              Row(children: [
                Expanded(child: Text('${field.$1}: ${field.$2}')),
                IconButton(
                  tooltip: localizations.copy_field(field.$1),
                  onPressed: () => Clipboard.setData(
                      ClipboardData(text: field.$2.toString())),
                  icon: const Icon(Icons.copy),
                ),
              ]),
          if (chameleonTagToFrequency(currentSavedCard.tag) ==
              TagFrequency.hf) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    "${localizations.sak}: ${bytesToHex(u8ToBytes(currentSavedCard.sak))}",
                    softWrap: true,
                    overflow: TextOverflow.visible,
                  ),
                ),
                IconButton(
                  tooltip: localizations.copy_field(localizations.sak),
                  onPressed: () async {
                    ClipboardData data = ClipboardData(
                        text: currentSavedCard.sak == 0
                            ? localizations.unavailable
                            : bytesToHex(u8ToBytes(currentSavedCard.sak)));
                    await Clipboard.setData(data);
                  },
                  icon: const Icon(Icons.copy),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    "${localizations.atqa}: ${currentSavedCard.atqa.isNotEmpty ? bytesToHexSpace(currentSavedCard.atqa) : localizations.unavailable}",
                    softWrap: true,
                    overflow: TextOverflow.visible,
                  ),
                ),
                IconButton(
                  tooltip: localizations.copy_field(localizations.atqa),
                  onPressed: () async {
                    ClipboardData data = ClipboardData(
                        text: currentSavedCard.atqa.isNotEmpty
                            ? bytesToHex(currentSavedCard.atqa)
                            : localizations.unavailable);
                    await Clipboard.setData(data);
                  },
                  icon: const Icon(Icons.copy),
                ),
              ],
            ),
            if (isMifareClassic(currentSavedCard.tag))
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(height: 8),
                  ElevatedButton(
                      onPressed:
                          (mfClassicGetKeysFromDump(currentSavedCard.data)
                                  .isNotEmpty)
                              ? () async {
                                  List<Uint8List> keys =
                                      mfClassicGetKeysFromDump(
                                          currentSavedCard.data);
                                  await showDialog(
                                    context: context,
                                    builder: (BuildContext context) {
                                      return DictionaryExportMenu(keys: keys);
                                    },
                                  );
                                }
                              : null,
                      child: Text(localizations.export_to_dictionary)),
                ],
              ),
            if (isMifareUltralight(currentSavedCard.tag))
              Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        "${localizations.ultralight_version}: ${currentSavedCard.extraData.ultralightVersion.isNotEmpty ? bytesToHexSpace(currentSavedCard.extraData.ultralightVersion) : localizations.unavailable}",
                        softWrap: true,
                        overflow: TextOverflow.visible,
                      ),
                    ),
                    IconButton(
                      tooltip: localizations.copy_field(
                          localizations.ultralight_version),
                      onPressed: () async {
                        ClipboardData data = ClipboardData(
                            text: currentSavedCard
                                    .extraData.ultralightVersion.isNotEmpty
                                ? bytesToHexSpace(currentSavedCard
                                    .extraData.ultralightVersion)
                                : localizations.unavailable);
                        await Clipboard.setData(data);
                      },
                      icon: const Icon(Icons.copy),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        "${localizations.ultralight_signature}: ${currentSavedCard.extraData.ultralightSignature.isNotEmpty ? bytesToHexSpace(currentSavedCard.extraData.ultralightSignature) : localizations.unavailable}",
                        softWrap: true,
                        overflow: TextOverflow.visible,
                      ),
                    ),
                    IconButton(
                      tooltip: localizations.copy_field(
                          localizations.ultralight_signature),
                      onPressed: () async {
                        ClipboardData data = ClipboardData(
                            text: currentSavedCard
                                    .extraData.ultralightSignature.isNotEmpty
                                ? bytesToHexSpace(currentSavedCard
                                    .extraData.ultralightSignature)
                                : localizations.unavailable);
                        await Clipboard.setData(data);
                      },
                      icon: const Icon(Icons.copy),
                    ),
                  ],
                ),
                _buildUltralightHexDump(),
              ]),
            if (isMifareClassic(currentSavedCard.tag) ||
                isMifareUltralight(currentSavedCard.tag) ||
                currentSavedCard.tag == TagType.st25ta)
              _buildNdefCard(localizations),
            if (currentSavedCard.tag == TagType.desfire)
              _buildDesfireSummaryCard(),
            if (currentSavedCard.tag == TagType.mifarePlus)
              _buildMifarePlusSummaryCard(),
          ],
        ],
      )),
      actions: [
        Wrap(
            spacing: 4,
            runSpacing: 4,
            alignment: WrapAlignment.end,
            children: [
              IconButton(
                tooltip: localizations.move_card,
                onPressed: () async {
                  await widget.onMove(currentSavedCard);
                  _refreshCardData();
                },
                icon: const Icon(Icons.drive_file_move_outline),
              ),
              IconButton(
                tooltip: localizations.edit_card,
                onPressed: () async {
                  await showDialog(
                    context: context,
                    builder: (BuildContext context) {
                      return CardEditMenu(tagSave: currentSavedCard);
                    },
                  );
                  _refreshCardData();
                },
                icon: const Icon(Icons.edit),
              ),
              IconButton(
                tooltip: localizations.duplicate_card,
                onPressed: () {
                  var cards = appState.sharedPreferencesProvider.getCards();
                  var duplicate = CardSave.fromJson(currentSavedCard.toJson());
                  duplicate.id = const Uuid().v4();
                  duplicate.name =
                      "${currentSavedCard.name} (${localizations.copy})";
                  cards.add(duplicate);
                  appState.sharedPreferencesProvider.setCards(cards);
                  appState.changesMade();
                  Navigator.pop(context);
                },
                icon: const Icon(Icons.copy_all),
              ),
              if (isMifareClassic(currentSavedCard.tag) ||
                  isMifareUltralight(currentSavedCard.tag))
                IconButton(
                  tooltip: localizations.dump_editor,
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => DumpEditor(
                          cardSave: currentSavedCard,
                          onSave: (dumpData) {
                            // Update card data
                            var updatedCard = CardSave(
                              id: currentSavedCard.id,
                              uid: currentSavedCard.uid,
                              sak: currentSavedCard.sak,
                              atqa: currentSavedCard.atqa,
                              name: currentSavedCard.name,
                              tag: currentSavedCard.tag,
                              data: dumpData,
                              ats: currentSavedCard.ats,
                              extraData: currentSavedCard.extraData,
                              folderId: currentSavedCard.folderId,
                              color: currentSavedCard.color,
                            );

                            // Update the card in storage
                            var cards =
                                appState.sharedPreferencesProvider.getCards();
                            for (int i = 0; i < cards.length; i++) {
                              if (cards[i].id == currentSavedCard.id) {
                                cards[i] = updatedCard;
                                break;
                              }
                            }
                            appState.sharedPreferencesProvider.setCards(cards);
                            appState.changesMade();
                            Navigator.pop(
                                context); // Close the card view dialog
                          },
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.edit_document),
                ),
              IconButton(
                tooltip: localizations.export,
                onPressed: () async {
                  final flipperText = chameleonTagToFrequency(
                              currentSavedCard.tag) ==
                          TagFrequency.lf
                      ? cardSaveToFlipperRfid(currentSavedCard)
                      : cardSaveToFlipperNfc(currentSavedCard);
                  final flipperExt = chameleonTagToFrequency(
                              currentSavedCard.tag) ==
                          TagFrequency.lf
                      ? '.rfid'
                      : '.nfc';
                  await showDialog(
                    context: context,
                    builder: (BuildContext context) {
                      return AlertDialog(
                        title: Text(localizations.select_save_format),
                        actions: [
                          if (isMifareClassic(currentSavedCard.tag))
                            ElevatedButton(
                              onPressed: () async {
                                await saveTag(currentSavedCard, context, true);
                                if (context.mounted) {
                                  Navigator.pop(context);
                                }
                              },
                              child: Text(localizations.save_as(".bin")),
                            ),
                          if (flipperText != null)
                            ElevatedButton(
                              onPressed: () async {
                                final safeName = currentSavedCard.name
                                    .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
                                await FilePicker.saveFile(
                                  dialogTitle: '${localizations.output_file}:',
                                  fileName: '$safeName$flipperExt',
                                  bytes: Uint8List.fromList(
                                      utf8.encode(flipperText)),
                                );
                                if (context.mounted) {
                                  Navigator.pop(context);
                                }
                              },
                              child: Text(
                                  localizations.save_as("Flipper $flipperExt")),
                            ),
                          ElevatedButton(
                            onPressed: () async {
                              await saveTag(currentSavedCard, context, false);
                              if (context.mounted) {
                                Navigator.pop(context);
                              }
                            },
                            child: Text(localizations.save_as(".json")),
                          ),
                        ],
                      );
                    },
                  );
                  if (context.mounted) {
                    Navigator.pop(context);
                  }
                },
                icon: const Icon(Icons.download_rounded),
              ),
              IconButton(
                tooltip: localizations.delete,
                onPressed: () async {
                  if (appState.sharedPreferencesProvider.getConfirmDelete() ==
                      true) {
                    var confirm = await showDialog(
                      context: context,
                      builder: (BuildContext context) {
                        return ConfirmDeletionMenu(
                            thingBeingDeleted: currentSavedCard.name);
                      },
                    );

                    if (confirm != true) {
                      return;
                    }
                  }
                  var tags = appState.sharedPreferencesProvider.getCards();
                  List<CardSave> output = [];
                  for (var tagTest in tags) {
                    if (tagTest.id != currentSavedCard.id) {
                      output.add(tagTest);
                    }
                  }
                  appState.sharedPreferencesProvider.setCards(output);
                  appState.changesMade();
                  if (context.mounted) {
                    Navigator.pop(context);
                  }
                },
                icon: const Icon(Icons.delete_outline),
              ),
              ElevatedButton(
                onPressed: () {
                  Navigator.pop(context);
                },
                child: Text(localizations.ok),
              ),
            ]),
      ],
    );
  }
}

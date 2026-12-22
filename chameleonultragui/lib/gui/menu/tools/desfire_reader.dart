import 'dart:convert';

import 'package:chameleonultragui/generated/i18n/app_localizations.dart';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/desfire/desfire.dart';
import 'package:chameleonultragui/helpers/general.dart';
import 'package:chameleonultragui/helpers/ndef.dart';
import 'package:chameleonultragui/main.dart';
import 'package:chameleonultragui/sharedprefsprovider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

class DesfireReaderMenu extends StatefulWidget {
  const DesfireReaderMenu({super.key});

  @override
  State<DesfireReaderMenu> createState() => _DesfireReaderMenuState();
}

class _DesfireReaderMenuState extends State<DesfireReaderMenu> {
  DesfireCardDump? _dump;
  bool _scanning = false;
  bool _emulating = false;
  String _status = '';
  String _error = '';
  String _emulateMessage = '';

  Future<void> _emulateInActiveSlot() async {
    final dump = _dump;
    final appState = context.read<ChameleonGUIState>();
    final communicator = appState.communicator;
    if (dump == null || communicator == null) return;

    setState(() {
      _emulating = true;
      _error = '';
      _emulateMessage = '';
    });

    try {
      final slot = await communicator.getActiveSlot();
      await uploadDesfireDumpToSlot(
        communicator,
        slot,
        dump,
        slotName: dump.version.productName,
      );
      if (mounted) {
        setState(() {
          _emulating = false;
          _emulateMessage =
              'Uploaded to Slot ${slot + 1} (${dump.version.productName}) and saved.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _emulating = false;
          _error = 'Emulate upload failed: $e';
        });
      }
    }
  }

  Future<void> _scanCard() async {
    final appState = context.read<ChameleonGUIState>();
    final communicator = appState.communicator;
    if (communicator == null) {
      setState(() {
        _error = 'No device connected';
      });
      return;
    }

    setState(() {
      _scanning = true;
      _error = '';
      _status = 'Switching to reader mode...';
    });

    try {
      if (!await communicator.isReaderDeviceMode()) {
        await communicator.setReaderDeviceMode(true);
      }

      final session = IsoDepSession.fromCommunicator(communicator);
      final reader = DesfireReader(session);
      final dump = await reader.scanCard(
        onProgress: (msg) {
          if (mounted) {
            setState(() {
              _status = msg;
            });
          }
        },
      );

      if (mounted) {
        setState(() {
          _dump = dump;
          _scanning = false;
          _status = '';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _scanning = false;
          _status = '';
          _error = e.toString();
        });
      }
    }
  }

  List<NdefRecord> _tryDecodeType4Ndef(Uint8List data) {
    // NFC Forum Type 4 NDEF file starts with a 2-byte big-endian NLEN.
    if (data.length < 4) return const [];
    final nlen = (data[0] << 8) | data[1];
    if (nlen <= 0 || 2 + nlen > data.length) return const [];
    try {
      return NdefCodec.decodeMessage(data.sublist(2, 2 + nlen));
    } catch (_) {
      return const [];
    }
  }

  String _formatAscii(Uint8List data) {
    return String.fromCharCodes(
      data.map((b) => (b >= 0x20 && b <= 0x7E) ? b : 0x2E),
    );
  }

  Widget _buildFileTile(DesfireFileDump file) {
    final settings = file.settings;
    final subtitleParts = <String>[];
    if (settings != null) {
      subtitleParts.add('${settings.fileTypeName} • ${settings.commModeName}');
      if (settings.fileSize != null) {
        subtitleParts.add('${settings.fileSize} B');
      } else if (settings.recordSize != null) {
        subtitleParts.add(
            '${settings.currentRecords ?? 0}/${settings.maxRecords ?? 0} × ${settings.recordSize} B');
      }
    }

    final ndefRecords =
        file.data != null ? _tryDecodeType4Ndef(file.data!) : const <NdefRecord>[];

    return Padding(
      padding: const EdgeInsets.only(left: 12, right: 8, bottom: 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'File 0x${file.fileId.toRadixString(16).padLeft(2, '0').toUpperCase()}'
                '${subtitleParts.isNotEmpty ? ' — ${subtitleParts.join(' • ')}' : ''}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (settings != null) ...[
                const SizedBox(height: 2),
                Text(
                  settings.accessSummary,
                  style: const TextStyle(fontSize: 12),
                ),
              ],
              if (file.value != null) ...[
                const SizedBox(height: 4),
                SelectableText('Value: ${file.value}'),
              ],
              if (ndefRecords.isNotEmpty) ...[
                const SizedBox(height: 6),
                const Text(
                  'NDEF Records:',
                  style: TextStyle(fontWeight: FontWeight.w500, fontSize: 12),
                ),
                for (final rec in ndefRecords)
                  SelectableText('• ${rec.displayValue}'),
              ],
              if (file.data != null && file.data!.isNotEmpty) ...[
                const SizedBox(height: 6),
                SelectableText(
                  bytesToHexSpace(file.data!),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
                const SizedBox(height: 2),
                SelectableText(
                  _formatAscii(file.data!),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                ),
              ],
              if (file.error != null) ...[
                const SizedBox(height: 4),
                Text(
                  file.error!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDumpView(DesfireCardDump dump) {
    final v = dump.version;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${v.productName} (${v.storageDescription})',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 16),
                ),
                const SizedBox(height: 6),
                SelectableText('UID: ${bytesToHexSpace(v.uid)}'),
                Text('Vendor: ${v.vendorName}'),
                Text('HW: v${v.hwMajor}.${v.hwMinor}  •  SW: v${v.swMajor}.${v.swMinor}'),
                Text(
                    'Batch: ${bytesToHexSpace(v.batchNumber)}  •  Prod: W${v.productionWeek.toString().padLeft(2, '0')}/${v.productionYear}'),
                if (dump.freeMemory != null)
                  Text('Free memory: ${dump.freeMemory} bytes'),
                if (dump.masterKeySettings != null)
                  Text(
                      'PICC Master: ${dump.masterKeySettings!.keyTypeName} '
                      '(max keys: ${dump.masterKeySettings!.maxKeys}, '
                      'free listing: ${dump.masterKeySettings!.allowListingWithoutMasterKey ? "yes" : "no"})'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Applications (${dump.applications.length})',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        if (dump.applications.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('No applications listed (or listing requires PICC authentication).'),
          ),
        for (final app in dump.applications)
          Card(
            child: ExpansionTile(
              title: Text(
                'AID ${app.aidHex}',
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              subtitle: Text(
                app.keySettings != null
                    ? '${app.keySettings!.keyTypeName} • ${app.files.length} file(s)'
                    : '${app.files.length} file(s)',
              ),
              children: [
                if (app.error != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      app.error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                for (final file in app.files) _buildFileTile(file),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;

    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('MIFARE DESFire Reader')),
          if (_dump != null)
            IconButton(
              tooltip: 'Copy JSON',
              icon: const Icon(Icons.copy),
              onPressed: () async {
                final jsonText =
                    const JsonEncoder.withIndent('  ').convert(_dump!.toJson());
                await Clipboard.setData(ClipboardData(text: jsonText));
              },
            ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Reads MIFARE DESFire / EV1 / EV2 / EV3 hardware version, '
                'applications, file metadata, and unauthenticated files over '
                'ISO14443-4 (106 kbps).',
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: _scanning || _emulating ? null : _scanCard,
                icon: _scanning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.nfc),
                label: Text(_scanning
                    ? (_status.isEmpty ? 'Scanning...' : _status)
                    : 'Scan DESFire Card'),
              ),
              if (_dump != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _scanning || _emulating
                            ? null
                            : _emulateInActiveSlot,
                        icon: _emulating
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.sim_card_download),
                        label: Text(_emulating
                            ? 'Uploading...'
                            : 'Emulate in Slot'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _scanning || _emulating
                            ? null
                            : () {
                                final appState =
                                    context.read<ChameleonGUIState>();
                                final d = _dump!;
                                final cards = appState
                                    .sharedPreferencesProvider
                                    .getCards();
                                final encoded = Uint8List.fromList(utf8.encode(
                                    jsonEncode(d.toPersistenceJson())));
                                cards.add(CardSave(
                                  uid: bytesToHexSpace(d.version.uid),
                                  sak: 0x20,
                                  atqa: Uint8List.fromList([0x44, 0x03]),
                                  ats: Uint8List.fromList(
                                      [0x06, 0x75, 0x00, 0x81, 0x02, 0x80]),
                                  name: d.version.productName,
                                  tag: TagType.desfire,
                                  data: [encoded],
                                ));
                                appState.sharedPreferencesProvider
                                    .setCards(cards);
                                appState.changesMade();
                                setState(() {
                                  _emulateMessage =
                                      'Saved ${d.version.productName} (${d.applications.length} apps) to Saved Cards';
                                });
                              },
                        icon: const Icon(Icons.save),
                        label: const Text('Save to Cards'),
                      ),
                    ),
                  ],
                ),
              ],
              if (_emulateMessage.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _emulateMessage,
                  style: TextStyle(color: Theme.of(context).colorScheme.primary),
                ),
              ],
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  _error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (_dump != null) ...[
                const SizedBox(height: 12),
                _buildDumpView(_dump!),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(localizations.close),
        ),
      ],
    );
  }
}

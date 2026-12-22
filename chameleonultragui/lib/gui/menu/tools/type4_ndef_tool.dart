import 'package:chameleonultragui/generated/i18n/app_localizations.dart';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/desfire/desfire.dart';
import 'package:chameleonultragui/helpers/general.dart';
import 'package:chameleonultragui/helpers/type4/type4_ndef.dart';
import 'package:chameleonultragui/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

class Type4NdefToolMenu extends StatefulWidget {
  const Type4NdefToolMenu({super.key});

  @override
  State<Type4NdefToolMenu> createState() => _Type4NdefToolMenuState();
}

class _Type4NdefToolMenuState extends State<Type4NdefToolMenu>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // Tab 1: Type 4 / NTAG 424 DNA Reader
  Type4TagDump? _dump;
  bool _busy = false;
  String _status = '';
  String _error = '';

  // Tab 2: ST25TA Slot NDEF Editor
  String _payloadMode = 'url'; // 'url' | 'text' | 'hex'
  final TextEditingController _payloadController = TextEditingController(
      text: 'https://github.com/RfidResearchGroup/ChameleonUltra');
  bool _readOnly = false;
  String _slotStatus = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _payloadController.dispose();
    super.dispose();
  }

  Future<void> _scanType4Tag() async {
    final communicator = context.read<ChameleonGUIState>().communicator;
    if (communicator == null) {
      setState(() => _error = 'No device connected');
      return;
    }

    setState(() {
      _busy = true;
      _error = '';
      _status = 'Scanning ISO14443-A anti-collision...';
    });

    try {
      if (!await communicator.isReaderDeviceMode()) {
        await communicator.setReaderDeviceMode(true);
      }
      final card = await communicator.scan14443aTag();
      if (card == null) {
        setState(() {
          _busy = false;
          _status = '';
          _error = 'No ISO14443-A tag detected';
        });
        return;
      }

      final session = IsoDepSession.fromCommunicator(communicator);
      final dump = await Type4NdefReader(session).readTag(
        card,
        onProgress: (m) {
          if (mounted) setState(() => _status = m);
        },
      );

      if (mounted) {
        setState(() {
          _dump = dump;
          _busy = false;
          _status = '';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '';
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _emulateScannedDump() async {
    final dump = _dump;
    final communicator = context.read<ChameleonGUIState>().communicator;
    if (dump == null || communicator == null) return;

    setState(() {
      _busy = true;
      _error = '';
      _status = 'Uploading Type 4 NDEF to active ST25TA slot...';
    });

    try {
      final slot = await communicator.getActiveSlot();
      await uploadSt25taToSlot(
        communicator,
        slot,
        dump.ndefMessage,
        identity: CardData(
          uid: dump.uid,
          atqa: dump.atqa,
          sak: dump.sak,
          ats: dump.ats,
        ),
        readOnly: dump.isReadOnly,
        slotName: dump.chipFamily,
      );
      if (mounted) {
        setState(() {
          _busy = false;
          _status = 'Emulating Type 4 NDEF in slot ${slot + 1}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = '';
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _readSt25taSlot() async {
    final communicator = context.read<ChameleonGUIState>().communicator;
    if (communicator == null) return;
    setState(() {
      _busy = true;
      _error = '';
      _slotStatus = '';
    });
    try {
      final res = await communicator.st25taGetNdef();
      setState(() {
        _payloadMode = 'hex';
        _payloadController.text = bytesToHexSpace(res.$1);
        _readOnly = res.$2;
        _slotStatus =
            'Loaded ${res.$1.length} NDEF bytes (readOnly=${res.$2})';
        _busy = false;
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _writeSt25taSlot() async {
    final communicator = context.read<ChameleonGUIState>().communicator;
    if (communicator == null) return;
    setState(() {
      _busy = true;
      _error = '';
      _slotStatus = '';
    });
    try {
      Uint8List ndefBytes;
      if (_payloadMode == 'url') {
        ndefBytes = buildUriNdefMessage(_payloadController.text.trim());
      } else if (_payloadMode == 'text') {
        ndefBytes = buildTextNdefMessage(_payloadController.text);
      } else {
        ndefBytes =
            hexToBytes(_payloadController.text.replaceAll(RegExp(r'\s+'), ''));
      }
      final slot = await communicator.getActiveSlot();
      await uploadSt25taToSlot(
        communicator,
        slot,
        ndefBytes,
        readOnly: _readOnly,
        slotName: 'Type 4 NDEF',
      );
      setState(() {
        _busy = false;
        _slotStatus =
            'Wrote ${ndefBytes.length} NDEF bytes to ST25TA slot ${slot + 1}';
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    final dump = _dump;

    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('Type 4 NDEF (ST25TA) & NTAG 424 DNA')),
          if (dump != null)
            IconButton(
              tooltip: 'Copy NDEF hex',
              icon: const Icon(Icons.copy),
              onPressed: () async {
                await Clipboard.setData(
                    ClipboardData(text: bytesToHexSpace(dump.ndefMessage)));
              },
            ),
        ],
      ),
      content: SizedBox(
        width: 520,
        height: 440,
        child: Column(
          children: [
            TabBar(
              controller: _tabController,
              tabs: const [
                Tab(text: 'Type 4 / 424 DNA Reader'),
                Tab(text: 'ST25TA Slot Writer'),
              ],
            ),
            if (_error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _error,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.error, fontSize: 12),
                ),
              ),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  // Tab 1: Reader
                  SingleChildScrollView(
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ElevatedButton.icon(
                          onPressed: _busy ? null : _scanType4Tag,
                          icon: const Icon(Icons.nfc),
                          label: Text(_busy
                              ? (_status.isEmpty ? 'Scanning...' : _status)
                              : 'Scan Type 4 / NTAG 424 DNA Tag'),
                        ),
                        if (dump != null) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _emulateScannedDump,
                            icon: const Icon(Icons.sim_card),
                            label: const Text('Emulate in Active ST25TA Slot'),
                          ),
                          if (!_busy && _status.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(_status,
                                  style: TextStyle(
                                      color:
                                          Theme.of(context).colorScheme.primary,
                                      fontSize: 12)),
                            ),
                          const SizedBox(height: 8),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(dump.chipFamily,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15)),
                                  SelectableText(
                                      'UID: ${bytesToHexSpace(dump.uid)}'),
                                  Text(
                                      'NDEF: ${dump.ndefMessage.length} B / Max ${dump.maxNdefSize} B • '
                                      '${dump.isReadOnly ? "Read-Only" : "Writable"}'),
                                  if (dump.records.isNotEmpty) ...[
                                    const Divider(height: 14),
                                    for (final rec in dump.records)
                                      SelectableText('• ${rec.displayValue}'),
                                  ],
                                  if (dump.sdmInspection != null) ...[
                                    const Divider(height: 14),
                                    const Text(
                                      'NTAG 424 DNA SDM / SUN Mirror Detected:',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold),
                                    ),
                                    for (final e in dump
                                        .sdmInspection!.detectedParams.entries)
                                      SelectableText('  ${e.key}: ${e.value}'),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  // Tab 2: ST25TA Slot Writer
                  SingleChildScrollView(
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Write up to 3,582 bytes of phone-readable NFC Forum '
                          'Type 4 NDEF directly into an ST25TA emulation slot.',
                          style: TextStyle(fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: _payloadMode,
                          decoration: const InputDecoration(
                            labelText: 'Payload Format',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 'url', child: Text('URL / URI Record')),
                            DropdownMenuItem(
                                value: 'text', child: Text('Plain Text Record')),
                            DropdownMenuItem(
                                value: 'hex', child: Text('Raw NDEF Message (hex)')),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _payloadMode = v);
                          },
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _payloadController,
                          maxLines: 5,
                          decoration: const InputDecoration(
                            labelText: 'NDEF Content',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Read-Only (block phone writes)'),
                          value: _readOnly,
                          onChanged: (v) => setState(() => _readOnly = v),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _busy ? null : _readSt25taSlot,
                                icon: const Icon(Icons.download),
                                label: const Text('Read Active Slot'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: _busy ? null : _writeSt25taSlot,
                                icon: const Icon(Icons.save),
                                label: const Text('Emulate in Active Slot'),
                              ),
                            ),
                          ],
                        ),
                        if (_slotStatus.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(_slotStatus,
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    fontSize: 12)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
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

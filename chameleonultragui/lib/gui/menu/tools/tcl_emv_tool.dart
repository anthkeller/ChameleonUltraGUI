import 'package:chameleonultragui/generated/i18n/app_localizations.dart';
import 'package:chameleonultragui/helpers/definitions.dart';
import 'package:chameleonultragui/helpers/general.dart';
import 'package:chameleonultragui/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

/// Parses compact BER-TLV tags returned by ISO14443-4 / EMV commands for display.
List<String> parseEmvSummaryLines(Uint8List data) {
  final lines = <String>[];
  if (data.isEmpty) return lines;
  lines.add('Raw (${data.length} bytes): ${bytesToHexSpace(data)}');

  // Extract printable ASCII runs >= 4 chars (e.g., Visa/Mastercard/PPSE labels).
  final asciiRuns = <String>[];
  final buf = StringBuffer();
  for (final b in data) {
    if (b >= 0x20 && b <= 0x7E) {
      buf.writeCharCode(b);
    } else {
      if (buf.length >= 4) asciiRuns.add(buf.toString());
      buf.clear();
    }
  }
  if (buf.length >= 4) asciiRuns.add(buf.toString());
  if (asciiRuns.isNotEmpty) {
    lines.add('ASCII strings: ${asciiRuns.join(" | ")}');
  }
  return lines;
}

class TclEmvToolMenu extends StatefulWidget {
  const TclEmvToolMenu({super.key});

  @override
  State<TclEmvToolMenu> createState() => _TclEmvToolMenuState();
}

class _TclEmvToolMenuState extends State<TclEmvToolMenu>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // Tab 1: EMV / Reader APDU
  final TextEditingController _apduController = TextEditingController(
      text: '00 A4 04 00 0E 32 50 41 59 2E 53 59 53 2E 44 44 46 30 31 00');
  final List<String> _apduLog = [];
  bool _busy = false;
  String _error = '';

  // Tab 2: Static T=CL Responder
  final TextEditingController _matchCmdController =
      TextEditingController(text: '00 A4 04 00 07 D2 76 00 00 85 01 01 00');
  final TextEditingController _staticRespController =
      TextEditingController(text: '90 00');

  // Tab 3: HID Seos Slot Config
  final TextEditingController _seosOidController = TextEditingController();
  final TextEditingController _seosDataTagController = TextEditingController();
  final TextEditingController _seosDataController = TextEditingController();
  final TextEditingController _seosDivController = TextEditingController();
  final TextEditingController _seosAuthKeyController = TextEditingController();
  final TextEditingController _seosPrivEncController = TextEditingController();
  final TextEditingController _seosPrivMacController = TextEditingController();
  String _seosStatus = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _apduController.dispose();
    _matchCmdController.dispose();
    _staticRespController.dispose();
    _seosOidController.dispose();
    _seosDataTagController.dispose();
    _seosDataController.dispose();
    _seosDivController.dispose();
    _seosAuthKeyController.dispose();
    _seosPrivEncController.dispose();
    _seosPrivMacController.dispose();
    super.dispose();
  }

  Future<void> _runEmvScan() async {
    final communicator = context.read<ChameleonGUIState>().communicator;
    if (communicator == null) {
      setState(() => _error = 'No device connected');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      if (!await communicator.isReaderDeviceMode()) {
        await communicator.setReaderDeviceMode(true);
      }
      final resp = await communicator.hf14a4EmvScan();
      final lines = parseEmvSummaryLines(resp);
      setState(() {
        _apduLog.insert(
            0,
            '[EMV Scan]\n'
            '${lines.isEmpty ? "No EMV data returned" : lines.join("\n")}');
        _busy = false;
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _sendReaderApdu() async {
    final communicator = context.read<ChameleonGUIState>().communicator;
    if (communicator == null) {
      setState(() => _error = 'No device connected');
      return;
    }
    final cleanHex = _apduController.text.replaceAll(RegExp(r'\s+'), '');
    if (cleanHex.isEmpty || cleanHex.length.isOdd) {
      setState(() => _error = 'Enter an even number of hex characters');
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      if (!await communicator.isReaderDeviceMode()) {
        await communicator.setReaderDeviceMode(true);
      }
      final cmdBytes = hexToBytes(cleanHex);
      final resp = await communicator.hf14a4ReaderApdu(cmdBytes);
      setState(() {
        _apduLog.insert(
            0,
            'TX: ${bytesToHexSpace(cmdBytes)}\n'
            'RX: ${bytesToHexSpace(resp)}');
        _busy = false;
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _addStaticPair() async {
    final communicator = context.read<ChameleonGUIState>().communicator;
    if (communicator == null) {
      setState(() => _error = 'No device connected');
      return;
    }
    try {
      final cmdBytes =
          hexToBytes(_matchCmdController.text.replaceAll(RegExp(r'\s+'), ''));
      final respBytes =
          hexToBytes(_staticRespController.text.replaceAll(RegExp(r'\s+'), ''));
      await communicator.hf14a4AddStaticResponse(cmdBytes, respBytes);
      setState(() {
        _error = '';
        _apduLog.insert(
            0,
            '[Static Rule Added]\n'
            'IF: ${bytesToHexSpace(cmdBytes)}\n'
            'REPLY: ${bytesToHexSpace(respBytes)}');
      });
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  Future<void> _clearStaticPairs() async {
    final communicator = context.read<ChameleonGUIState>().communicator;
    if (communicator == null) return;
    try {
      await communicator.hf14a4ClearStaticResponses();
      setState(() {
        _error = '';
        _apduLog.insert(0, '[Static Rules Cleared]');
      });
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  Future<void> _loadSeosSlot() async {
    final communicator = context.read<ChameleonGUIState>().communicator;
    if (communicator == null) return;
    setState(() {
      _busy = true;
      _seosStatus = '';
      _error = '';
    });
    try {
      final seos = await communicator.seosReadEmuData();
      setState(() {
        _seosDataController.text = bytesToHexSpace(seos.data);
        _seosOidController.text = bytesToHexSpace(seos.oid);
        _seosDataTagController.text = bytesToHexSpace(seos.dataTag);
        _seosDivController.text = bytesToHexSpace(seos.diversifier);
        _seosStatus =
            'Loaded Seos slot (hashAlg=${seos.hashAlg}, encrAlg=${seos.encrAlg})';
        _busy = false;
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _saveSeosSlot() async {
    final communicator = context.read<ChameleonGUIState>().communicator;
    if (communicator == null) return;
    setState(() {
      _busy = true;
      _seosStatus = '';
      _error = '';
    });
    try {
      final slot = await communicator.getActiveSlot();
      await communicator.setReaderDeviceMode(false);
      await communicator.enableSlot(slot, TagFrequency.hf, true);
      await communicator.activateSlot(slot);
      await communicator.setSlotType(slot, TagType.seos);
      await communicator.seosWriteEmuData(SeosEmuData(
        data: hexToBytes(_seosDataController.text.replaceAll(RegExp(r'\s+'), '')),
        oid: hexToBytes(_seosOidController.text.replaceAll(RegExp(r'\s+'), '')),
        dataTag: hexToBytes(
            _seosDataTagController.text.replaceAll(RegExp(r'\s+'), '')),
        diversifier:
            hexToBytes(_seosDivController.text.replaceAll(RegExp(r'\s+'), '')),
      ));

      final k1 = _seosAuthKeyController.text.replaceAll(RegExp(r'\s+'), '');
      final k2 = _seosPrivEncController.text.replaceAll(RegExp(r'\s+'), '');
      final k3 = _seosPrivMacController.text.replaceAll(RegExp(r'\s+'), '');
      if (k1.isNotEmpty || k2.isNotEmpty || k3.isNotEmpty) {
        await communicator.seosWriteEmuKeys(
            hexToBytes(k1), hexToBytes(k2), hexToBytes(k3));
      }
      await communicator.saveSlotData();
      setState(() {
        _busy = false;
        _seosStatus = 'Saved HID Seos configuration to slot ${slot + 1}';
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

    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('ISO14443-4 (T=CL), EMV & Seos')),
          if (_apduLog.isNotEmpty)
            IconButton(
              tooltip: 'Copy log',
              icon: const Icon(Icons.copy),
              onPressed: () async {
                await Clipboard.setData(
                    ClipboardData(text: _apduLog.join('\n\n')));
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
                Tab(text: 'EMV / APDU'),
                Tab(text: 'T=CL Responder'),
                Tab(text: 'HID Seos Slot'),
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
                  // Tab 1: EMV / APDU
                  SingleChildScrollView(
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: _busy ? null : _runEmvScan,
                                icon: const Icon(Icons.credit_card),
                                label: const Text('EMV / PPSE Scan'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: _busy
                                  ? null
                                  : () {
                                      _apduController.text =
                                          '00 A4 04 00 07 D2 76 00 00 85 01 01 00';
                                    },
                              child: const Text('NDEF AID'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _apduController,
                          decoration: const InputDecoration(
                            labelText: 'ISO14443-4 Reader APDU (hex)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ElevatedButton.icon(
                          onPressed: _busy ? null : _sendReaderApdu,
                          icon: const Icon(Icons.send),
                          label: const Text('Send APDU'),
                        ),
                        const SizedBox(height: 10),
                        for (final entry in _apduLog)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: SelectableText(entry,
                                  style: const TextStyle(
                                      fontFamily: 'RobotoMono', fontSize: 12)),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Tab 2: Static T=CL Responder
                  SingleChildScrollView(
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Configure static APDU command → response pairs on an '
                          'ISO14443-4 (T=CL) emulation slot.',
                          style: TextStyle(fontSize: 12),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _matchCmdController,
                          decoration: const InputDecoration(
                            labelText: 'Expected Command APDU (hex)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _staticRespController,
                          decoration: const InputDecoration(
                            labelText: 'Response APDU (hex)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: _addStaticPair,
                                icon: const Icon(Icons.add),
                                label: const Text('Add Rule'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              onPressed: _clearStaticPairs,
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('Clear All'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  // Tab 3: HID Seos Slot Config
                  SingleChildScrollView(
                    padding: const EdgeInsets.only(top: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _busy ? null : _loadSeosSlot,
                                icon: const Icon(Icons.download),
                                label: const Text('Read Active Seos Slot'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton.icon(
                                onPressed: _busy ? null : _saveSeosSlot,
                                icon: const Icon(Icons.save),
                                label: const Text('Write to Active Slot'),
                              ),
                            ),
                          ],
                        ),
                        if (_seosStatus.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(_seosStatus,
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    fontSize: 12)),
                          ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _seosOidController,
                          decoration: const InputDecoration(
                              labelText: 'ADF OID (hex)',
                              border: OutlineInputBorder()),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _seosDataTagController,
                          decoration: const InputDecoration(
                              labelText: 'Data Tag (hex)',
                              border: OutlineInputBorder()),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _seosDataController,
                          decoration: const InputDecoration(
                              labelText: 'SIO / Credential Data (hex)',
                              border: OutlineInputBorder()),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _seosDivController,
                          decoration: const InputDecoration(
                              labelText: 'Diversifier (hex)',
                              border: OutlineInputBorder()),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _seosAuthKeyController,
                          decoration: const InputDecoration(
                              labelText: 'Auth Key (16-byte hex, optional)',
                              border: OutlineInputBorder()),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _seosPrivEncController,
                          decoration: const InputDecoration(
                              labelText: 'Privacy Enc Key (16-byte hex)',
                              border: OutlineInputBorder()),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _seosPrivMacController,
                          decoration: const InputDecoration(
                              labelText: 'Privacy MAC Key (16-byte hex)',
                              border: OutlineInputBorder()),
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

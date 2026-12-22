import 'package:chameleonultragui/generated/i18n/app_localizations.dart';
import 'package:chameleonultragui/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

class Em4x05ScanResult {
  final int configWord;
  final int uid;
  final int uidHi;
  final bool isEm4x69;
  final int uidBlock;

  const Em4x05ScanResult({
    required this.configWord,
    required this.uid,
    required this.uidHi,
    required this.isEm4x69,
    required this.uidBlock,
  });

  String get chipName => isEm4x69 ? 'EM4x69 (64-bit UID)' : 'EM4205 / EM4305';

  String get uidHex {
    final lo = uid.toRadixString(16).padLeft(8, '0').toUpperCase();
    if (!isEm4x69) return lo;
    final hi = uidHi.toRadixString(16).padLeft(8, '0').toUpperCase();
    return '$hi$lo';
  }

  String get configHex =>
      '0x${configWord.toRadixString(16).padLeft(8, '0').toUpperCase()}';

  int get dataRateDivisor {
    final code = configWord & 0x3F;
    if (code == 0x07) return 8;
    if (code == 0x0F) return 16;
    if (code == 0x1F) return 32;
    if (code == 0x27) return 40;
    if (code == 0x3F) return 64;
    return code + 1;
  }

  String get encodingName {
    final enc = (configWord >> 6) & 0x03;
    switch (enc) {
      case 0:
        return 'Manchester';
      case 1:
        return 'Biphase';
      case 2:
        return 'FSK';
      case 3:
        return 'PSK';
      default:
        return 'Unknown ($enc)';
    }
  }

  int get lastWordRead => (configWord >> 8) & 0x0F;
  bool get readerTalkFirst => ((configWord >> 13) & 0x01) != 0;
  bool get readLoginRequired => ((configWord >> 14) & 0x01) != 0;
  bool get writeLoginRequired => ((configWord >> 15) & 0x01) != 0;

  String toSummaryString() {
    return '$chipName\n'
        'UID: $uidHex (block $uidBlock)\n'
        'Config Word: $configHex\n'
        'Modulation: $encodingName @ RF/$dataRateDivisor\n'
        'Last Word Read (LWR): $lastWordRead\n'
        'RTF: ${readerTalkFirst ? "Yes" : "No"} • '
        'Read Login: ${readLoginRequired ? "Yes" : "No"} • '
        'Write Login: ${writeLoginRequired ? "Yes" : "No"}';
  }
}

class Em4x05ReaderMenu extends StatefulWidget {
  const Em4x05ReaderMenu({super.key});

  @override
  State<Em4x05ReaderMenu> createState() => _Em4x05ReaderMenuState();
}

class _Em4x05ReaderMenuState extends State<Em4x05ReaderMenu> {
  final TextEditingController _passwordController =
      TextEditingController(text: '00000000');
  Em4x05ScanResult? _result;
  bool _scanning = false;
  String _error = '';

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _scanTag() async {
    final appState = context.read<ChameleonGUIState>();
    final communicator = appState.communicator;
    if (communicator == null) {
      setState(() => _error = 'No device connected');
      return;
    }

    final cleanPwd = _passwordController.text.replaceAll(RegExp(r'\s+'), '');
    final pwd = int.tryParse(cleanPwd.isEmpty ? '0' : cleanPwd, radix: 16);
    if (pwd == null || cleanPwd.length > 8) {
      setState(() => _error = 'Password must be up to 8 hex characters');
      return;
    }

    setState(() {
      _scanning = true;
      _error = '';
    });

    try {
      if (!await communicator.isReaderDeviceMode()) {
        await communicator.setReaderDeviceMode(true);
      }
      final res = await communicator.scanEM4X05(password: pwd);
      if (mounted) {
        setState(() {
          _result = Em4x05ScanResult(
            configWord: res.$1,
            uid: res.$2,
            uidHi: res.$3,
            isEm4x69: res.$4,
            uidBlock: res.$5,
          );
          _scanning = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _scanning = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    final res = _result;

    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('EM4x05 / EM4305 Reader')),
          if (res != null)
            IconButton(
              tooltip: 'Copy summary',
              icon: const Icon(Icons.copy),
              onPressed: () async {
                await Clipboard.setData(
                    ClipboardData(text: res.toSummaryString()));
              },
            ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Scans 125 kHz EM4205, EM4305, and EM4x69 transponders using '
                'Reader-Talk-First commands to read the UID and configuration word.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passwordController,
                decoration: const InputDecoration(
                  labelText: 'Login Password (32-bit hex, optional)',
                  hintText: '00000000',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: _scanning ? null : _scanTag,
                icon: _scanning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sensors),
                label: Text(_scanning ? 'Scanning EM4x05...' : 'Scan EM4x05 Tag'),
              ),
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  _error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (res != null) ...[
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          res.chipName,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                        const SizedBox(height: 6),
                        SelectableText('UID: ${res.uidHex} (Block ${res.uidBlock})'),
                        SelectableText('Config Word: ${res.configHex}'),
                        Text(
                            'Modulation: ${res.encodingName} @ RF/${res.dataRateDivisor}'),
                        Text('Last Word Read (LWR): ${res.lastWordRead}'),
                        Text(
                            'RTF: ${res.readerTalkFirst ? "Yes" : "No"} • '
                            'Read Login: ${res.readLoginRequired ? "Yes" : "No"} • '
                            'Write Login: ${res.writeLoginRequired ? "Yes" : "No"}'),
                      ],
                    ),
                  ),
                ),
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

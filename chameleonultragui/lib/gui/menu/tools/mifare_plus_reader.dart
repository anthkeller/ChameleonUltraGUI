import 'dart:convert';

import 'package:chameleonultragui/generated/i18n/app_localizations.dart';
import 'package:chameleonultragui/helpers/desfire/desfire.dart';
import 'package:chameleonultragui/helpers/general.dart';
import 'package:chameleonultragui/helpers/mifare_plus/mifare_plus.dart';
import 'package:chameleonultragui/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

class MifarePlusReaderMenu extends StatefulWidget {
  const MifarePlusReaderMenu({super.key});

  @override
  State<MifarePlusReaderMenu> createState() => _MifarePlusReaderMenuState();
}

class _MifarePlusReaderMenuState extends State<MifarePlusReaderMenu> {
  MifarePlusCardInfo? _info;
  bool _scanning = false;
  bool _emulating = false;
  String _status = '';
  String _error = '';

  Future<void> _emulateInActiveSlot() async {
    final info = _info;
    if (info == null) return;
    final appState = context.read<ChameleonGUIState>();
    final communicator = appState.communicator;
    if (communicator == null) {
      setState(() {
        _error = 'No device connected';
      });
      return;
    }

    setState(() {
      _emulating = true;
      _error = '';
      _status = 'Configuring MIFARE Plus slot...';
    });

    try {
      final slot = await communicator.getActiveSlot();
      await uploadMifarePlusToSlot(
        communicator,
        slot,
        info,
        slotName: info.variant,
      );
      if (mounted) {
        setState(() {
          _emulating = false;
          _status = 'Emulating ${info.variant} in slot ${slot + 1}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _emulating = false;
          _status = '';
          _error = e.toString();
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

      setState(() {
        _status = 'Scanning ISO14443-A anti-collision...';
      });
      final card = await communicator.scan14443aTag();
      if (card == null) {
        if (mounted) {
          setState(() {
            _scanning = false;
            _status = '';
            _error = 'No ISO14443-A card detected';
          });
        }
        return;
      }

      final session = IsoDepSession.fromCommunicator(communicator);
      final reader = MifarePlusReader(session);
      final info = await reader.inspectCard(
        card,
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
          _info = info;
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

  Widget _buildInfoCard(MifarePlusCardInfo info) {
    final v = info.versionInfo;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${info.variant} (${info.memorySize})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 6),
            Text('Security Level: ${info.securityLevel.label}'),
            SelectableText('UID: ${bytesToHexSpace(info.uid)}'),
            Text(
                'ATQA: ${bytesToHexSpace(info.atqa)}  •  SAK: 0x${info.sak.toRadixString(16).padLeft(2, '0').toUpperCase()}'),
            if (info.ats.isNotEmpty)
              SelectableText('ATS: ${bytesToHexSpace(info.ats)}'),
            Text('ISO14443-4: ${info.supportsIsoDep ? "Yes" : "No"}  •  '
                'SL3 Auth: ${info.sl3AuthResponsive ? "Responsive" : "Not detected"}'),
            if (v != null) ...[
              const Divider(height: 16),
              Text('Vendor: ${v.vendorName}'),
              Text('HW: v${v.hwMajor}.${v.hwMinor}  •  SW: v${v.swMajor}.${v.swMinor}'),
              Text(
                  'Batch: ${bytesToHexSpace(v.batchNumber)}  •  Prod: W${v.productionWeek.toString().padLeft(2, '0')}/${v.productionYear}'),
            ],
            if (info.notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(info.notes, style: const TextStyle(fontSize: 12)),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;

    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('MIFARE Plus Reader')),
          if (_info != null)
            IconButton(
              tooltip: 'Copy JSON',
              icon: const Icon(Icons.copy),
              onPressed: () async {
                final text =
                    const JsonEncoder.withIndent('  ').convert(_info!.toJson());
                await Clipboard.setData(ClipboardData(text: text));
              },
            ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Identifies MIFARE Plus S / X / SE / EV1 / EV2 variant, '
                'memory size, Security Level (SL0–SL3), ATS metadata, and '
                'EV1/EV2 hardware version over ISO14443-4 (106 kbps).',
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                onPressed: (_scanning || _emulating) ? null : _scanCard,
                icon: _scanning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.nfc),
                label: Text(_scanning
                    ? (_status.isEmpty ? 'Scanning...' : _status)
                    : 'Scan MIFARE Plus Card'),
              ),
              if (_info != null) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed:
                      (_scanning || _emulating) ? null : _emulateInActiveSlot,
                  icon: _emulating
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sim_card),
                  label: Text(_emulating
                      ? 'Uploading to Slot...'
                      : 'Emulate in Active Slot'),
                ),
              ],
              if (!_scanning && !_emulating && _status.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _status,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w500),
                ),
              ],
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  _error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (_info != null) ...[
                const SizedBox(height: 12),
                _buildInfoCard(_info!),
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

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/config.dart';
import '../../core/server_address.dart';

/// What the user picked in [askServerAddress]: an address, or null for the build's default.
class ServerChoice {
  const ServerChoice(this.address);
  final String? address;
}

/// Ask for the StoryForge server address. Returns null when the user cancels.
Future<ServerChoice?> askServerAddress(BuildContext context, {required String current, bool signsOut = false}) =>
    showDialog<ServerChoice>(
      context: context,
      builder: (_) => _ServerAddressDialog(current: current, signsOut: signsOut),
    );

/// Owns its TextEditingController so it is disposed only after the dialog's exit animation.
class _ServerAddressDialog extends StatefulWidget {
  const _ServerAddressDialog({required this.current, required this.signsOut});
  final String current;
  final bool signsOut;

  @override
  State<_ServerAddressDialog> createState() => _ServerAddressDialogState();
}

class _ServerAddressDialogState extends State<_ServerAddressDialog> {
  late final _controller = TextEditingController(text: widget.current);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    try {
      Navigator.of(context).pop(ServerChoice(normalizeServerAddress(_controller.text)));
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return AlertDialog(
      title: const Text('Server address'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'The computer running StoryForge, as this phone sees it. On the same Wi-Fi, that is the '
              'computer\'s Wi-Fi address and port 8000.',
              style: t.bodyMedium,
            ),
            const SizedBox(height: SfSpace.md),
            TextField(
              key: const Key('server-address-field'),
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.url,
              autocorrect: false,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: 'Address',
                hintText: 'http://192.168.1.20:8000',
                errorText: _error,
                errorMaxLines: 3,
              ),
            ),
            const SizedBox(height: SfSpace.sm),
            Text('Default for this build: ${AppConfig.apiBaseUrl}', style: t.bodySmall),
            if (widget.signsOut) ...[
              const SizedBox(height: SfSpace.sm),
              Text('Changing the server signs you out.', style: t.bodySmall),
            ],
          ],
        ),
      ),
      actions: [
        if (widget.current != AppConfig.apiBaseUrl)
          TextButton(
            onPressed: () => Navigator.of(context).pop(const ServerChoice(null)),
            child: const Text('Use default'),
          ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

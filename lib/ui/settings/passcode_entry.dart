import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../l10n/strings.dart';
import '../../data/app_passcode.dart';
import '../../theme/tokens.dart';

/// One entry step, shared by setup, changes and the full-screen lock.
class PasscodeEntry extends StatefulWidget {
  const PasscodeEntry({
    super.key,
    required this.prompt,
    required this.onSubmit,
    this.autofocus = true,
  });
  final String prompt;
  final Future<String?> Function(String) onSubmit;
  final bool autofocus;

  @override
  State<PasscodeEntry> createState() => _PasscodeEntryState();
}

class _PasscodeEntryState extends State<PasscodeEntry> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pin = _controller.text;
    if (_busy) return;
    if (!AppPasscode.valid(pin)) {
      setState(() => _error = context.l10n.enterSixDigits);
      return;
    }
    _controller.clear();
    setState(() {
      _busy = true;
      _error = null;
    });
    final strings = context.l10n;
    String? error;
    try {
      error = await widget.onSubmit(pin);
    } catch (_) {
      error = strings.couldntCheckThePasscodeTryAgain;
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.prompt,
            textAlign: TextAlign.center,
            style: NotesText.title3.copyWith(color: colors.label),
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: CupertinoTextField(
              controller: _controller,
              autofocus: widget.autofocus,
              readOnly: _busy,
              obscureText: true,
              autofillHints: null,
              maxLength: 6,
              enableSuggestions: false,
              autocorrect: false,
              enableIMEPersonalizedLearning: false,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textAlign: TextAlign.center,
              placeholder: context.l10n.sixDigitPasscode,
              padding: const EdgeInsets.all(12),
              style: NotesText.body.copyWith(color: colors.label),
              decoration: BoxDecoration(
                color: colors.cell,
                borderRadius: BorderRadius.circular(12),
              ),
              onSubmitted: (_) => _submit(),
            ),
          ),
          if (_error != null)
            Semantics(
              liveRegion: true,
              child: Text(_error!, style: NotesText.footnote.copyWith(color: colors.destructive)),
            ),
          CupertinoButton(
            onPressed: _busy ? null : _submit,
            child: _busy ? const CupertinoActivityIndicator() : Text(context.l10n.continueLabel),
          ),
        ],
      ),
    );
  }
}

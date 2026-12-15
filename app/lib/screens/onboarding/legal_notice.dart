import 'dart:async';

import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/routes.dart';
import '../../config.dart';
import '../../design/widgets/widgets.dart';
import '../../l10n/strings.dart';
import '../../state/user_prefs.dart';

/// Opens a Terms / Privacy page in the in-app browser; a toast if it fails.
Future<void> openLegalPage(BuildContext context, Uri uri) async {
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
  } catch (_) {
    ok = false;
  }
  if (!ok && context.mounted) AppNav.toast(context, S.of(context).couldNotOpen);
}

/// A decision must come from the affirmative button. Closing a sheet,
/// following a link or disposing a screen never records acceptance.
Future<bool> confirmLegal(BuildContext context) async {
  final prefs = context.read<UserPrefs>();
  if (prefs.legalAccepted) return true;
  // A second deep link can arrive while a decision is already on screen.
  if (_deciding[prefs] == true) return false;
  _deciding[prefs] = true;
  try {
    final accepted = await showKSheet<bool>(context, builder: (_) => const _LegalSheet());
    if (accepted != true || !context.mounted) return false;
    await prefs.acceptLegal();
    return true;
  } finally {
    _deciding[prefs] = null;
  }
}

final _deciding = Expando<bool>();

/// Keep both choices in reach, including with large type and in landscape.
/// If a keyboard leaves very little room, the entire sheet can scroll.
class _LegalSheet extends StatelessWidget {
  const _LegalSheet();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final accept = KButton(
      key: const ValueKey('accept-terms'),
      label: s.agreeAndContinue,
      onTap: () => Navigator.of(context).pop(true),
    );
    final cancel = KButton(
      key: const ValueKey('cancel-terms'),
      label: s.cancel,
      variant: KButtonVariant.secondary,
      onTap: () => Navigator.of(context).pop(false),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxHeight < 520 || KContentWidth.tight(context);
        final sideBySide = bounds.maxWidth >= 480;
        final actions = sideBySide
            ? Row(
                children: [
                  Expanded(child: cancel),
                  const SizedBox(width: 12),
                  Expanded(child: accept),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [accept, const SizedBox(height: 8), cancel],
              );
        final copy = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              header: true,
              child: Text(
                s.beforeWatching,
                textAlign: TextAlign.center,
                style: KText.forText(
                  (compact ? KText.heading : KText.title).copyWith(color: context.colors.ink),
                  s.beforeWatching,
                ),
              ),
            ),
            SizedBox(height: compact ? 8 : 14),
            const LegalNotice(),
          ],
        );
        final pinActions = bounds.maxHeight >= (sideBySide ? 164 : 236);
        final content = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pinActions) Flexible(child: SingleChildScrollView(child: copy)) else copy,
            SizedBox(height: compact ? 10 : 16),
            actions,
          ],
        );
        return Padding(
          padding: compact ? const EdgeInsets.fromLTRB(16, 4, 16, 10) : const EdgeInsets.fromLTRB(20, 10, 20, 18),
          child: pinActions ? content : SingleChildScrollView(child: content),
        );
      },
    );
  }
}

/// The notice has no side effects. Terms and Privacy open the configured
/// pages and remain plain text when no destination is available.
class LegalNotice extends StatefulWidget {
  const LegalNotice({super.key, this.padding = EdgeInsets.zero});

  final EdgeInsetsGeometry padding;

  @override
  State<LegalNotice> createState() => _LegalNoticeState();
}

class _LegalNoticeState extends State<LegalNotice> {
  late final TapGestureRecognizer _termsTap = TapGestureRecognizer()..onTap = () => _open(AppConfig.termsUri);
  late final TapGestureRecognizer _privacyTap = TapGestureRecognizer()..onTap = () => _open(AppConfig.privacyUri);

  void _open(Uri? uri) {
    if (uri != null) unawaited(openLegalPage(context, uri));
  }

  @override
  void dispose() {
    _termsTap.dispose();
    _privacyTap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accepted = context.select<UserPrefs, bool>((p) => p.legalAccepted);
    if (accepted) return const SizedBox.shrink();
    final s = S.of(context);
    final c = context.colors;
    final terms = AppConfig.termsUri;
    final privacy = AppConfig.privacyUri;
    final linkStyle = TextStyle(
      color: c.ink,
      fontWeight: FontWeight.w500,
      decoration: TextDecoration.underline,
      decorationColor: c.inkMuted,
    );
    final style = KText.forText(KText.body.copyWith(fontSize: 14, height: 20 / 14, color: c.inkMuted), s.consentPrefix);
    return Padding(
      key: const ValueKey('legal-notice'),
      padding: widget.padding,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: s.consentPrefix),
            TextSpan(
              text: s.terms,
              style: terms == null ? null : linkStyle,
              recognizer: terms == null ? null : _termsTap,
            ),
            TextSpan(text: s.and),
            // Non-breaking space keeps the link on one line.
            TextSpan(
              text: s.privacyPolicy.replaceAll(' ', ' '),
              style: privacy == null ? null : linkStyle,
              recognizer: privacy == null ? null : _privacyTap,
            ),
            TextSpan(text: s.consentSuffix),
            TextSpan(text: '\n\n${s.consentUsageNote.trimLeft()}'),
          ],
        ),
        textAlign: TextAlign.center,
        style: style,
      ),
    );
  }
}

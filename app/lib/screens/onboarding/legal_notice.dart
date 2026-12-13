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

/// "By continuing, you confirm you are 18 or older and agree to our Terms
/// and Privacy Policy. We collect app usage stats and crash reports…" on the
/// first screen every new viewer sees
/// (Interests, FromInsta / Series when a link skipped setup). Terms and
/// Privacy Policy open [AppConfig.termsUri] / [AppConfig.privacyUri]; a link
/// that is not configured is plain text, never a dead link.
///
/// Shown until [UserPrefs.legalAccepted]. The screen records acceptance when
/// the viewer continues; with [acceptOnLeave] leaving the screen (Play, a
/// part, Close…) counts as continuing too.
class LegalNotice extends StatefulWidget {
  const LegalNotice({super.key, this.acceptOnLeave = false, this.padding = EdgeInsets.zero});

  final bool acceptOnLeave;
  final EdgeInsetsGeometry padding;

  @override
  State<LegalNotice> createState() => _LegalNoticeState();
}

class _LegalNoticeState extends State<LegalNotice> {
  late final TapGestureRecognizer _termsTap = TapGestureRecognizer()..onTap = () => _open(AppConfig.termsUri);
  late final TapGestureRecognizer _privacyTap = TapGestureRecognizer()..onTap = () => _open(AppConfig.privacyUri);
  UserPrefs? _prefs;
  bool _shown = false;

  void _open(Uri? uri) {
    if (uri != null) unawaited(openLegalPage(context, uri));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _prefs ??= context.read<UserPrefs>();
    // Another page pushed on top (a part, the series, a sheet) also counts as
    // continuing: the viewer may never come back to pop this one.
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) _acceptLater();
  }

  /// Records acceptance outside the build / teardown (listeners rebuild).
  void _acceptLater() {
    final prefs = _prefs;
    if (!widget.acceptOnLeave || !_shown || prefs == null || prefs.legalAccepted) return;
    scheduleMicrotask(() => unawaited(prefs.acceptLegal()));
  }

  @override
  void dispose() {
    _termsTap.dispose();
    _privacyTap.dispose();
    _acceptLater();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accepted = context.select<UserPrefs, bool>((p) => p.legalAccepted);
    if (accepted) return const SizedBox.shrink();
    _shown = true;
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
    final style = KText.forText(
      KText.caption.copyWith(fontSize: 12, height: 18 / 12, fontWeight: FontWeight.w400, color: c.inkMuted),
      s.consentPrefix,
    );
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
            TextSpan(text: s.termsSuffix),
            TextSpan(text: s.consentUsageNote),
          ],
        ),
        textAlign: TextAlign.center,
        style: style,
      ),
    );
  }
}

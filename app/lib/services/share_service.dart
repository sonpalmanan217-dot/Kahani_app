import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, rootBundle;
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../l10n/strings.dart';
import '../models/models.dart';

/// Where the viewer wants to post.
enum ShareTarget { whatsappStatus, instagramStory, whatsappChat, copyLink, system }

/// What to attach.
enum ShareMedia { clip, poster, none }

enum ShareOutcome { shared, copied, dismissed, failed }

/// Builds share links + captions and hands them to WhatsApp / Instagram /
/// the system share sheet.
///
/// WhatsApp Status and Instagram Story have no public "post directly" API
/// without native code, so they open the system share sheet with the media
/// attached (WhatsApp shows "My status", Instagram shows "Story").
/// WhatsApp chat opens WhatsApp directly with the caption.
class ShareService {
  ShareService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Public link for an episode: `https://kahani.app/k482` (app code) or
  /// `https://kahani.app/e/<id>`. Opens the app on that exact episode
  /// (or the store, then the episode after install).
  static Uri linkFor(Episode e) {
    final base = AppConfig.shareBaseUrl.replaceAll(RegExp(r'/+$'), '');
    return Uri.parse(e.hasCode ? '$base/${e.appCode.toLowerCase()}' : '$base/e/${Uri.encodeComponent(e.id)}');
  }

  /// Link without the scheme, for display: "kahani.app/k482".
  static String displayLink(Uri link) => link.toString().replaceFirst(RegExp(r'^https?://'), '');

  /// Ready caption: the episode's cliffhanger (or title) + "Watch Part 2 free on Kahani: <link>".
  static String captionFor(S s, Episode e, {String? lang}) {
    final l = lang ?? s.lang;
    final hook = e.cliffhangerFor(l).isNotEmpty ? e.cliffhangerFor(l) : e.titleFor(l);
    return s.shareCaption(hook, displayLink(linkFor(e)), part: e.partLabelFor(l));
  }

  Future<ShareOutcome> share({
    required ShareTarget target,
    required String caption,
    required Uri link,
    required Episode episode,
    ShareMedia media = ShareMedia.poster,
    String? subject,
    Rect? origin,
  }) async {
    try {
      switch (target) {
        case ShareTarget.copyLink:
          await Clipboard.setData(ClipboardData(text: link.toString()));
          return ShareOutcome.copied;
        case ShareTarget.whatsappChat:
          final text = Uri.encodeComponent(caption);
          for (final u in ['whatsapp://send?text=$text', 'https://wa.me/?text=$text']) {
            final uri = Uri.parse(u);
            if (await canLaunchUrl(uri) && await launchUrl(uri, mode: LaunchMode.externalApplication)) {
              return ShareOutcome.shared;
            }
          }
          return await _system(caption, subject, null, origin);
        case ShareTarget.whatsappStatus:
        case ShareTarget.instagramStory:
        case ShareTarget.system:
          final file = media == ShareMedia.none ? null : await _mediaFile(episode, media);
          return await _system(caption, subject, file, origin);
      }
    } catch (e) {
      debugPrint('Share failed: ${e.runtimeType}');
      return ShareOutcome.failed;
    }
  }

  /// [origin] anchors the share popover on iPad (required there; share_plus
  /// throws without it). Ignored on phones.
  Future<ShareOutcome> _system(String text, String? subject, XFile? file, Rect? origin) async {
    final result = await SharePlus.instance.share(
      ShareParams(text: text, subject: subject, files: file == null ? null : [file], sharePositionOrigin: origin),
    );
    return result.status == ShareResultStatus.dismissed ? ShareOutcome.dismissed : ShareOutcome.shared;
  }

  /// Poster image or 15s clip as a shareable file (null if unavailable).
  Future<XFile?> _mediaFile(Episode e, ShareMedia media) async {
    if (media == ShareMedia.clip && e.clipUrl.startsWith('http')) {
      final res = await _client.get(Uri.parse(e.clipUrl)).timeout(const Duration(seconds: 30));
      if (res.statusCode == 200) {
        return XFile.fromData(res.bodyBytes, mimeType: 'video/mp4', name: 'kahani-${e.id}.mp4');
      }
    }
    final poster = e.poster;
    if (poster.startsWith('asset:')) {
      final path = poster.substring(6);
      final data = await rootBundle.load(path);
      final ext = path.split('.').last;
      return XFile.fromData(data.buffer.asUint8List(), mimeType: 'image/$ext', name: 'kahani-${e.id}.$ext');
    }
    if (poster.startsWith('http')) {
      final res = await _client.get(Uri.parse(poster)).timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        final type = res.headers['content-type'] ?? 'image/jpeg';
        return XFile.fromData(res.bodyBytes, mimeType: type, name: 'kahani-${e.id}.${type.split('/').last}');
      }
    }
    return null;
  }
}

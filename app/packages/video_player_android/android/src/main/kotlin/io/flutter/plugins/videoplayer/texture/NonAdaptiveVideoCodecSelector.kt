// KAHANI FORK (see README.md): the texture player's video decoders never use adaptive
// (seamless) resolution switching.
package io.flutter.plugins.videoplayer.texture

import androidx.annotation.OptIn
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector

/**
 * [MediaCodecSelector.DEFAULT], with adaptive playback switched off for video decoders.
 *
 * Flutter's ImageReader texture (Impeller, API 29+) draws the whole decoder buffer and ignores
 * its crop rectangle. An adaptive decoder keeps one buffer size across HLS quality switches, so
 * after a switch the frame no longer fills its buffer: a lower quality showed small in the
 * top-left corner (over the rest of earlier, larger frames) and a higher one showed cropped
 * ("zoomed", the right and bottom cut off).
 *
 * A non-adaptive decoder is set up for the exact size of the current quality, and ExoPlayer
 * re-creates it when the size changes (`DISCARD_REASON_VIDEO_RESOLUTION_CHANGED`), so every
 * buffer is exactly one frame. The quality ladder itself still adapts
 * (`allowVideoNonSeamlessAdaptiveness`, on by default).
 */
@OptIn(UnstableApi::class)
internal object NonAdaptiveVideoCodecSelector : MediaCodecSelector {
  override fun getDecoderInfos(
      mimeType: String,
      requiresSecureDecoder: Boolean,
      requiresTunnelingDecoder: Boolean
  ): List<MediaCodecInfo> {
    val infos =
        MediaCodecSelector.DEFAULT.getDecoderInfos(
            mimeType, requiresSecureDecoder, requiresTunnelingDecoder)
    if (!MimeTypes.isVideo(mimeType)) return infos
    return infos.map { info ->
      if (!info.adaptive) {
        info
      } else {
        MediaCodecInfo.newInstance(
            info.name,
            info.mimeType,
            info.codecMimeType,
            info.capabilities,
            info.hardwareAccelerated,
            info.softwareOnly,
            info.vendor,
            /* forceDisableAdaptive= */ true,
            /* forceSecure= */ info.secure)
      }
    }
  }
}

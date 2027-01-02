package androidx.media3.exoplayer.rtsp;

import android.util.Log;
import androidx.annotation.Keep;
import com.google.common.collect.ImmutableMap;

/**
 * De lichte stream van de Reolink beschrijft zijn H.264-video zonder fmtp-regel.
 * media3 weigert dan de hele stream, ook het geluid. De echte instellingen
 * (SPS en PPS) staan ook in de video zelf, vóór elk sleutelbeeld. Hier geven we
 * dus alleen iets geldigs om mee te beginnen; de decoder past zich daarna aan.
 *
 * <p>Staat in dit package omdat {@link MediaDescription} niet openbaar is. De
 * aanroep wordt bij het bouwen in RtspMediaTrack gezet (zie build.gradle.kts).
 */
@Keep
final class MissingFmtp {
  /** H.264 High 4.0, 1280x720, zonder B-beelden. */
  private static final ImmutableMap<String, String> H264 =
      ImmutableMap.of(
          "packetization-mode", "1",
          "profile-level-id", "640028",
          "sprop-parameter-sets", "Z2QAKKy0AoAt2AiAAAADAIAAAA8HjBlQ,aO8PLIs=");

  private MissingFmtp() {}

  static ImmutableMap<String, String> parameters(MediaDescription media) {
    ImmutableMap<String, String> found = media.getFmtpParametersAsMap();
    if (!"H264".equalsIgnoreCase(media.rtpMapAttribute.mediaEncoding)
        || found.containsKey("sprop-parameter-sets")) {
      return found;
    }
    Log.i("BabywatchRtsp", "video zonder fmtp: instellingen komen uit de stream");
    return H264;
  }
}

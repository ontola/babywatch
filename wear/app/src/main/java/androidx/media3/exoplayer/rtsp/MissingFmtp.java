package androidx.media3.exoplayer.rtsp;

import android.util.Log;
import androidx.annotation.Keep;
import androidx.media3.extractor.ExtractorOutput;
import androidx.media3.extractor.TrackOutput;
import com.google.common.collect.ImmutableMap;

/**
 * De lichte stream van de Reolink beschrijft zijn H.264-video zonder fmtp-regel.
 * media3 weigert dan de hele stream, ook het geluid. De echte instellingen (SPS
 * en PPS) staan wel in de video zelf, vóór elk sleutelbeeld.
 *
 * <p>media3 wil al een videoformaat hebben voordat er video komt. Dat krijgt het
 * hier als plaatshouder; {@link InBandH264Output} houdt daarna alle video tegen
 * tot de echte instellingen er zijn. De plaatshouder is met opzet heel klein:
 * voor een groter beeld start media3 een nieuwe decoder, met de echte
 * instellingen.
 *
 * <p>Staat in dit package omdat {@link MediaDescription} niet openbaar is. De
 * aanroepen worden bij het bouwen in media3 gezet (zie build.gradle.kts).
 */
@Keep
public final class MissingFmtp {
  static final String TAG = "BabywatchRtsp";

  /** H.264 High 4.0, 176x144. */
  static final String PLACEHOLDER =
      "Z2QAKKy0FidgIgAAAwACAAADADweMGVA,aO8PLIs=";

  private static final ImmutableMap<String, String> H264 =
      ImmutableMap.of("packetization-mode", "1", "sprop-parameter-sets", PLACEHOLDER);

  private MissingFmtp() {}

  /** In plaats van media.getFmtpParametersAsMap() in RtspMediaTrack. */
  static ImmutableMap<String, String> parameters(MediaDescription media) {
    ImmutableMap<String, String> found = media.getFmtpParametersAsMap();
    if (!"H264".equalsIgnoreCase(media.rtpMapAttribute.mediaEncoding)
        || found.containsKey("sprop-parameter-sets")) {
      return found;
    }
    Log.i(TAG, "video zonder fmtp: instellingen komen uit de stream");
    return H264;
  }

  /** In plaats van output.track(id, type) in RtpH264Reader. */
  public static TrackOutput track(ExtractorOutput output, int id, int type) {
    return new InBandH264Output(output.track(id, type));
  }
}

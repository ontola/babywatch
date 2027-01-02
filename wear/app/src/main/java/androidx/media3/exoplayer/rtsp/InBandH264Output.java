package androidx.media3.exoplayer.rtsp;

import android.util.Base64;
import android.util.Log;
import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.DataReader;
import androidx.media3.common.Format;
import androidx.media3.common.util.CodecSpecificDataUtil;
import androidx.media3.common.util.ParsableByteArray;
import androidx.media3.container.NalUnitUtil;
import androidx.media3.extractor.TrackOutput;
import com.google.common.collect.ImmutableList;
import java.io.IOException;
import java.util.Arrays;

/**
 * Haalt de H.264-instellingen uit de video zelf als het formaat een plaatshouder
 * van {@link MissingFmtp} is. Tot de echte instellingen en een sleutelbeeld er
 * zijn gaat er geen video door: een decoder met verkeerde instellingen geeft
 * groen, kapot beeld. Bij elk ander formaat gaat alles ongewijzigd door.
 */
final class InBandH264Output implements TrackOutput {
  private static final int NAL_IDR = 5;
  private static final int NAL_SPS = 7;
  private static final int NAL_PPS = 8;
  private static final int MAX_BYTES = 4 * 1024 * 1024;

  private final TrackOutput out;

  /** Niet null zolang het formaat uit de video zelf moet komen. */
  @Nullable private Format placeholder;

  private byte[] buffer = new byte[64 * 1024];
  private int size;
  @Nullable private byte[] sps;
  @Nullable private byte[] pps;
  private boolean paramsChanged;
  private boolean started;

  /** Of het laatst gelezen beeld echt beeld bevat, en niet alleen instellingen. */
  private boolean hasPicture;

  InBandH264Output(TrackOutput out) {
    this.out = out;
  }

  @Override
  public void format(Format format) {
    out.format(format);
    placeholder = isPlaceholder(format) ? format : null;
  }

  private static boolean isPlaceholder(Format format) {
    if (format.initializationData.isEmpty()) return false;
    byte[] first = Base64.decode(MissingFmtp.PLACEHOLDER.split(",")[0], Base64.DEFAULT);
    byte[] data = format.initializationData.get(0);
    return data.length == first.length + 4
        && Arrays.equals(Arrays.copyOfRange(data, 4, data.length), first);
  }

  @Override
  public int sampleData(DataReader input, int length, boolean allowEndOfInput, int part)
      throws IOException {
    if (placeholder == null) return out.sampleData(input, length, allowEndOfInput, part);
    reserve(length);
    int read = input.read(buffer, size, length);
    if (read > 0) size += read;
    return read;
  }

  @Override
  public void sampleData(ParsableByteArray data, int length, int part) {
    if (placeholder == null) {
      out.sampleData(data, length, part);
      return;
    }
    reserve(length);
    data.readBytes(buffer, size, length);
    size += length;
  }

  private void reserve(int length) {
    // Delen van een beeld dat nooit afkwam.
    if (size + length > MAX_BYTES) size = 0;
    if (size + length > buffer.length) {
      buffer = Arrays.copyOf(buffer, Math.max(buffer.length * 2, size + length));
    }
  }

  @Override
  public void sampleMetadata(
      long timeUs, int flags, int sampleSize, int offset, @Nullable CryptoData cryptoData) {
    if (placeholder == null) {
      out.sampleMetadata(timeUs, flags, sampleSize, offset, cryptoData);
      return;
    }
    int end = size - offset;
    int start = end - sampleSize;
    size = 0;
    if (start < 0 || sampleSize <= 0) return;

    boolean key = readNals(start, end);
    if (key && paramsChanged && sps != null && pps != null) {
      Format real = realFormat(placeholder, sps, pps);
      if (real == null) return;
      Log.i(MissingFmtp.TAG, "video is " + real.width + "x" + real.height + " " + real.codecs);
      out.format(real);
      paramsChanged = false;
      started = true;
    }
    if (!started || !hasPicture) return;
    out.sampleData(new ParsableByteArray(Arrays.copyOfRange(buffer, start, end)), sampleSize);
    out.sampleMetadata(timeUs, key ? C.BUFFER_FLAG_KEY_FRAME : 0, sampleSize, 0, null);
  }

  /** Bewaart SPS en PPS uit dit beeld, en zegt of het een sleutelbeeld is. */
  private boolean readNals(int start, int end) {
    boolean key = false;
    hasPicture = false;
    int nal = nextStartCode(start, end);
    while (nal < end) {
      int from = nal + 4;
      int next = nextStartCode(from, end);
      if (from < next) {
        int type = buffer[from] & 0x1F;
        if (type == NAL_IDR) key = true;
        if (type >= 1 && type <= NAL_IDR) hasPicture = true;
        if (type == NAL_SPS || type == NAL_PPS) {
          byte[] old = type == NAL_SPS ? sps : pps;
          // Met startcode ervoor, zoals media3 ze in het formaat verwacht.
          byte[] found = Arrays.copyOfRange(buffer, nal, next);
          if (!Arrays.equals(old, found)) {
            paramsChanged = true;
            if (type == NAL_SPS) sps = found; else pps = found;
          }
        }
      }
      nal = next;
    }
    return key;
  }

  /** RtpH264Reader zet voor elk deel precies 00 00 00 01. */
  private int nextStartCode(int from, int end) {
    for (int i = from; i + 4 <= end; i++) {
      if (buffer[i] == 0 && buffer[i + 1] == 0 && buffer[i + 2] == 0 && buffer[i + 3] == 1) return i;
    }
    return end;
  }

  @Nullable
  private static Format realFormat(Format base, byte[] sps, byte[] pps) {
    try {
      NalUnitUtil.SpsData d = NalUnitUtil.parseSpsNalUnit(sps, 4, sps.length);
      return base.buildUpon()
          .setWidth(d.width)
          .setHeight(d.height)
          .setPixelWidthHeightRatio(d.pixelWidthHeightRatio)
          .setCodecs(
              CodecSpecificDataUtil.buildAvcCodecString(
                  d.profileIdc, d.constraintsFlagsAndReservedZero2Bits, d.levelIdc))
          .setInitializationData(ImmutableList.of(sps, pps))
          .build();
    } catch (RuntimeException e) {
      Log.w(MissingFmtp.TAG, "onleesbare SPS", e);
      return null;
    }
  }
}

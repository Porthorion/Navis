package com.ryanheise.just_audio;

import android.net.Uri;
import androidx.media3.datasource.DataSource;
import androidx.media3.datasource.DataSpec;
import androidx.media3.datasource.TransferListener;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.List;
import java.util.Map;

/**
 * BE-32: Media3 1.4.1's MediaExtractorCompat logs every IOException from its DataSource (open, reopen,
 * read) and treats it as the end of input (MediaExtractorCompat.java:484-486, 512-515), so a dropped
 * socket would end as a short "ok" render. {@link #wrap} records the first such failure at the data
 * source, still throwing it to the extractor; {@link #guard} rethrows it when the extractor reports the
 * end. A ParserException is not recorded (not an I/O loss), and one instance is used per job.
 */
final class NavisIoGuard {
    private volatile IOException first;

    DataSource.Factory wrap(DataSource.Factory inner) {
        return () -> new Recording(inner.createDataSource());
    }

    NavisCodecSource.Samples guard(NavisCodecSource.Samples s) {
        return new NavisCodecSource.Samples() {
            @Override public PcmSource.Info info() { return s.info(); }

            @Override
            public int read(ByteBuffer dst) throws IOException {
                int n = s.read(dst);
                if (n < 0) rethrow();
                return n;
            }

            @Override public long timeUs() { return s.timeUs(); }

            @Override
            public boolean advance() throws IOException {
                boolean more = s.advance();
                if (!more) rethrow();
                return more;
            }

            @Override public void close() { s.close(); }
        };
    }

    private void rethrow() throws IOException {
        IOException e = first;
        if (e != null) throw new IOException("source failed mid-render: " + e, e);
    }

    private void record(IOException e) {
        if (first == null) first = e;
    }

    private final class Recording implements DataSource {
        private final DataSource inner;

        Recording(DataSource inner) { this.inner = inner; }

        @Override public void addTransferListener(TransferListener l) { inner.addTransferListener(l); }

        @Override
        public long open(DataSpec spec) throws IOException {
            try {
                return inner.open(spec);
            } catch (IOException e) {
                record(e);
                throw e;
            }
        }

        @Override
        public int read(byte[] buffer, int offset, int length) throws IOException {
            try {
                return inner.read(buffer, offset, length);
            } catch (IOException e) {
                record(e);
                throw e;
            }
        }

        @Override public Uri getUri() { return inner.getUri(); }

        @Override public Map<String, List<String>> getResponseHeaders() { return inner.getResponseHeaders(); }

        @Override public void close() throws IOException { inner.close(); }
    }
}

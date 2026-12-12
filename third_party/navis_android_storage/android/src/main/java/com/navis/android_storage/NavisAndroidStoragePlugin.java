package com.navis.android_storage;

import android.content.Context;
import android.net.Uri;
import androidx.annotation.NonNull;
import androidx.documentfile.provider.DocumentFile;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMethodCodec;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.Arrays;

/** Read-only storage access to granted documents for engines launched by the media service. */
public final class NavisAndroidStoragePlugin implements FlutterPlugin {
    /** Largest single read, so a bad argument cannot allocate an arbitrary buffer. */
    private static final int MAX_READ = 1024 * 1024;

    private MethodChannel channel;
    private Context context;

    @Override public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        final BinaryMessenger messenger = binding.getBinaryMessenger();
        // Reads must never run on the main thread.
        channel = new MethodChannel(
            messenger,
            "com.navis.app/permanent_download_playback",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue());
        channel.setMethodCallHandler((call, result) -> {
            try {
                switch (call.method) {
                    case "exists": {
                        final DocumentFile document = DocumentFile.fromSingleUri(context, contentUri(call));
                        result.success(document != null && document.exists());
                        break;
                    }
                    case "length": {
                        final DocumentFile document = DocumentFile.fromSingleUri(context, contentUri(call));
                        final long length = document == null ? 0 : document.length();
                        if (length <= 0) throw new IOException("Document is missing or empty");
                        result.success(length);
                        break;
                    }
                    case "read":
                        result.success(read(contentUri(call), longArgument(call, "offset"), longArgument(call, "length")));
                        break;
                    default:
                        result.notImplemented();
                }
            } catch (Exception error) {
                result.error("SAF_STORAGE_ERROR", error.getMessage(), null);
            }
        });
    }

    private static Uri contentUri(MethodCall call) {
        final String locator = call.argument("uri");
        if (locator == null) throw new IllegalArgumentException("Document URI is required");
        final Uri uri = Uri.parse(locator);
        if (!"content".equals(uri.getScheme())) throw new IllegalArgumentException("Content URI is required");
        return uri;
    }

    private static long longArgument(MethodCall call, String name) {
        final Number value = call.argument(name);
        if (value == null || value.longValue() < 0) throw new IllegalArgumentException(name + " is required");
        return value.longValue();
    }

    /** At most {@code length} (capped) bytes from {@code offset}; empty at end of file. */
    private byte[] read(Uri uri, long offset, long length) throws IOException {
        final byte[] buffer = new byte[(int) Math.min(length, MAX_READ)];
        // ponytail: reopen+skip per chunk; O(n^2) on pipe-backed providers, keep a native handle if one ever matters.
        try (InputStream in = context.getContentResolver().openInputStream(uri)) {
            if (in == null) throw new IOException("Document could not be opened");
            seek(in, offset);
            int filled = 0;
            while (filled < buffer.length) {
                final int count = in.read(buffer, filled, buffer.length - filled);
                if (count < 0) break;
                filled += count;
            }
            return filled == buffer.length ? buffer : Arrays.copyOf(buffer, filled);
        }
    }

    private static void seek(InputStream in, long offset) throws IOException {
        if (offset == 0) return;
        if (in instanceof FileInputStream) {
            try {
                ((FileInputStream) in).getChannel().position(offset);
                return;
            } catch (IOException notSeekable) {
                // A pipe-backed provider: fall through to skipping.
            }
        }
        long left = offset;
        while (left > 0) {
            final long skipped = in.skip(left);
            if (skipped <= 0) {
                if (in.read() < 0) return; // end of file before offset
                left--;
            } else {
                left -= skipped;
            }
        }
    }

    @Override public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        channel = null;
        context = null;
    }
}

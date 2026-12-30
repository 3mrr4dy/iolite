package dev.usualbot.mobile;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.util.Base64;
import android.webkit.URLUtil;
import android.webkit.WebMessage;
import android.webkit.WebMessagePort;
import android.webkit.WebView;
import android.widget.Toast;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONException;
import org.json.JSONObject;

/** Saves one file at a time from the server's page to where the person picks. See assets/save.js. */
final class FileSaver {
    static final int REQUEST = 3;

    private final Activity activity;
    private final WebView web;
    private final AddressRules server;
    private final String script;
    private final ExecutorService disk = Executors.newSingleThreadExecutor();

    /** The file being saved, or null. Every callback checks it still belongs to this one. */
    private String current;
    private Uri target;
    private WebMessagePort port;
    /** Used only on {@link #disk}. */
    private OutputStream output;

    FileSaver(Activity activity, WebView web, AddressRules server) {
        this.activity = activity;
        this.web = web;
        this.server = server;
        try (InputStream file = activity.getAssets().open("save.js")) {
            ByteArrayOutputStream text = new ByteArrayOutputStream();
            byte[] part = new byte[8192];
            for (int count; (count = file.read(part)) > 0; ) text.write(part, 0, count);
            script = new String(text.toByteArray(), StandardCharsets.UTF_8);
        } catch (IOException missing) {
            throw new IllegalStateException(missing);
        }
    }

    /** For each document the server's page loads. */
    void install() {
        web.evaluateJavascript(script, null);
    }

    void start(String url, String disposition, String mime) {
        if (!server.contains(url) && !url.startsWith("blob:" + server.origin + "/")) return;
        cancel();
        String id = UUID.randomUUID().toString();
        current = id;
        web.evaluateJavascript(call("claim", id, url), json -> {
            if (!id.equals(current)) return;
            try {
                // "null" for a file that's gone, or a page without the script.
                JSONObject found = new JSONObject(json);
                String type = found.optString("type");
                if (type.isEmpty()) type = mime == null || mime.isEmpty() ? "application/octet-stream" : mime;
                type = type.split(";")[0].trim();
                String name = found.optString("name");
                if (name.isEmpty()) name = URLUtil.guessFileName(url, disposition, type);
                Intent pick = new Intent(Intent.ACTION_CREATE_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType(type)
                        .putExtra(Intent.EXTRA_TITLE, name.replaceAll("[/\\\\\\p{Cntrl}]", "_"));
                activity.startActivityForResult(pick, REQUEST);
            } catch (JSONException | ActivityNotFoundException failed) {
                fail();
            }
        });
    }

    /** The place picked, or null when the person cancelled. */
    void picked(Uri place) {
        if (current == null) {
            // Android restarted the app under the picker, so the file's contents are gone.
            if (place != null) {
                delete(place);
                say(R.string.save_failed);
            }
            return;
        }
        if (place == null) {
            cancel();
            return;
        }
        String id = current;
        target = place;
        web.evaluateJavascript(call("begin", id), ready -> {
            if (!id.equals(current)) return;
            if (!"true".equals(ready) || !server.contains(web.getUrl())) {
                fail();
                return;
            }
            WebMessagePort[] ends = web.createWebMessageChannel();
            port = ends[0];
            port.setWebMessageCallback(new WebMessagePort.WebMessageCallback() {
                @Override
                public void onMessage(WebMessagePort from, WebMessage message) {
                    if (id.equals(current)) received(id, place, message.getData());
                }
            });
            web.postWebMessage(
                    new WebMessage("usual-save:" + id, new WebMessagePort[] {ends[1]}), Uri.parse(server.origin));
        });
    }

    private void received(String id, Uri place, String data) {
        boolean piece = data != null && data.startsWith("+");
        if (!piece && !"done".equals(data)) {
            fail();
            return;
        }
        disk.execute(() -> {
            boolean written = write(place, piece ? data.substring(1) : null);
            activity.runOnUiThread(() -> {
                if (!id.equals(current)) return;
                if (!written) {
                    fail();
                } else if (piece) {
                    port.postMessage(new WebMessage("next"));
                } else {
                    target = null;
                    finish();
                    say(R.string.saved);
                }
            });
        });
    }

    /** Appends a piece, or with none ends the file (which may be empty). */
    private boolean write(Uri place, String piece) {
        try {
            if (output == null) output = activity.getContentResolver().openOutputStream(place, "wt");
            if (output == null) return false;
            if (piece != null) {
                output.write(Base64.decode(piece, Base64.DEFAULT));
            } else {
                OutputStream whole = output;
                output = null;
                whole.close();
            }
            return true;
        } catch (IOException | RuntimeException failed) {
            return false;
        }
    }

    /** Stops the save in progress and removes the part already written. */
    void cancel() {
        if (current == null) return;
        web.evaluateJavascript(call("drop", current), null);
        Uri partial = target;
        finish();
        disk.execute(() -> {
            try {
                if (output != null) output.close();
            } catch (IOException ignored) {
                // It's deleted next.
            }
            output = null;
        });
        if (partial != null) delete(partial);
    }

    void close() {
        cancel();
        disk.shutdown();
    }

    private void fail() {
        cancel();
        say(R.string.save_failed);
    }

    private void finish() {
        if (port != null) port.close();
        port = null;
        target = null;
        current = null;
    }

    private void delete(Uri place) {
        disk.execute(() -> {
            try {
                DocumentsContract.deleteDocument(activity.getContentResolver(), place);
            } catch (Exception kept) {
                // Some places don't allow it. An unfinished file stays there.
            }
        });
    }

    private void say(int words) {
        Toast.makeText(activity, words, Toast.LENGTH_SHORT).show();
    }

    private static String call(String name, String... arguments) {
        StringBuilder text = new StringBuilder("window.usualSaver?.").append(name).append("(");
        for (int at = 0; at < arguments.length; at++) {
            if (at > 0) text.append(",");
            text.append(JSONObject.quote(arguments[at]));
        }
        return text.append(")").toString();
    }
}

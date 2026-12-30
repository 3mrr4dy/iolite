package dev.usualbot.mobile;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.Message;
import android.provider.MediaStore;
import android.webkit.MimeTypeMap;
import android.webkit.PermissionRequest;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import java.io.IOException;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;

/** What the page asks the phone for: files, a photo, the microphone and new windows. */
final class PageChrome extends WebChromeClient {
    static final int FILES = 1;
    static final int MICROPHONE = 2;

    private final MainActivity activity;
    private final AddressRules server;
    private ValueCallback<Uri[]> files;
    private Uri photo;
    private PermissionRequest microphone;
    private WebView popup;

    PageChrome(MainActivity activity, AddressRules server) {
        this.activity = activity;
        this.server = server;
    }

    // Files

    @Override
    public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback, FileChooserParams params) {
        answer(null);
        files = callback;
        Set<String> types = types(params.getAcceptTypes());
        if (params.isCaptureEnabled() && types.contains("image/*") && takePhoto()) return true;

        Intent pick = new Intent(Intent.ACTION_GET_CONTENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType(types.size() == 1 ? types.iterator().next() : "*/*")
                .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, params.getMode() == FileChooserParams.MODE_OPEN_MULTIPLE);
        if (types.size() > 1) pick.putExtra(Intent.EXTRA_MIME_TYPES, types.toArray(new String[0]));
        try {
            activity.startActivityForResult(pick, FILES);
        } catch (ActivityNotFoundException none) {
            answer(null);
            activity.say(R.string.no_app);
        }
        return true;
    }

    private boolean takePhoto() {
        try {
            photo = CaptureProvider.newPhoto(activity);
            Intent camera = new Intent(MediaStore.ACTION_IMAGE_CAPTURE)
                    .putExtra(MediaStore.EXTRA_OUTPUT, photo)
                    .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION | Intent.FLAG_GRANT_READ_URI_PERMISSION);
            camera.setClipData(ClipData.newRawUri("", photo));
            activity.startActivityForResult(camera, FILES);
            return true;
        } catch (IOException | ActivityNotFoundException none) {
            photo = null;
            return false;
        }
    }

    void picked(int result, Intent data) {
        List<Uri> chosen = new ArrayList<>();
        if (result == Activity.RESULT_OK) {
            if (photo != null) {
                if (CaptureProvider.hasPhoto(activity, photo)) chosen.add(photo);
            } else if (data != null) {
                ClipData several = data.getClipData();
                if (several != null) {
                    for (int at = 0; at < several.getItemCount(); at++) add(chosen, several.getItemAt(at).getUri());
                } else {
                    add(chosen, data.getData());
                }
            }
        }
        answer(chosen.isEmpty() ? null : chosen.toArray(new Uri[0]));
    }

    /** A picker app could name one of our own private files, which the page would then upload. */
    private void add(List<Uri> chosen, Uri uri) {
        if (uri != null && "content".equals(uri.getScheme())
                && !CaptureProvider.authority(activity).equals(uri.getAuthority())) {
            chosen.add(uri);
        }
    }

    private void answer(Uri[] uris) {
        ValueCallback<Uri[]> waiting = files;
        files = null;
        photo = null;
        if (waiting != null) waiting.onReceiveValue(uris);
    }

    private static Set<String> types(String[] accept) {
        Set<String> types = new LinkedHashSet<>();
        for (String entry : accept) {
            for (String part : entry.split(",")) {
                String type = part.trim().toLowerCase(Locale.ROOT);
                if (type.isEmpty()) continue;
                if (type.startsWith(".")) type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(type.substring(1));
                // One the phone has no type for would be greyed out, so show everything.
                if (type == null || !type.contains("/")) return Set.of("*/*");
                types.add(type);
            }
        }
        return types.isEmpty() ? Set.of("*/*") : types;
    }

    // Microphone

    @Override
    public void onPermissionRequest(PermissionRequest request) {
        String origin = request.getOrigin().toString();
        String[] wanted = request.getResources();
        boolean allowed = server.contains(origin.endsWith("/") ? origin : origin + "/")
                && wanted.length == 1 && wanted[0].equals(PermissionRequest.RESOURCE_AUDIO_CAPTURE);
        if (!allowed) {
            request.deny();
        } else if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO)
                == PackageManager.PERMISSION_GRANTED) {
            request.grant(wanted);
        } else {
            if (microphone != null) microphone.deny();
            microphone = request;
            activity.requestPermissions(new String[] {Manifest.permission.RECORD_AUDIO}, MICROPHONE);
        }
    }

    @Override
    public void onPermissionRequestCanceled(PermissionRequest request) {
        if (request == microphone) microphone = null;
    }

    void microphoneAnswered(boolean granted) {
        PermissionRequest request = microphone;
        microphone = null;
        if (request == null) return;
        if (granted) request.grant(new String[] {PermissionRequest.RESOURCE_AUDIO_CAPTURE});
        else request.deny();
    }

    // New windows

    /**
     * There are no second windows, but the page opens a blank one on the tap and sends it to a
     * provider's sign-in later (Web/src/features/apps/signInPage.ts). So an unseen web view waits
     * for that address, loads nothing, and hands it to {@link MainActivity#open}.
     */
    @Override
    @SuppressLint("SetJavaScriptEnabled")
    public boolean onCreateWindow(WebView view, boolean dialog, boolean gesture, Message result) {
        if (!gesture) return false;
        closePopup();
        WebView waiting = new WebView(activity);
        popup = waiting;
        waiting.getSettings().setJavaScriptEnabled(true);
        waiting.getSettings().setAllowFileAccess(false);
        waiting.getSettings().setAllowContentAccess(false);
        waiting.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView window, WebResourceRequest request) {
                if (request.isForMainFrame()) hand(waiting, request.getUrl().toString());
                return true;
            }

            @Override
            public WebResourceResponse shouldInterceptRequest(WebView window, WebResourceRequest request) {
                if (request.isForMainFrame() && request.getMethod().equals("GET")) {
                    String url = request.getUrl().toString();
                    activity.runOnUiThread(() -> hand(waiting, url));
                }
                return PageClient.blocked();
            }
        });
        waiting.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onCloseWindow(WebView window) {
                if (popup == waiting) closePopup();
            }
        });
        ((WebView.WebViewTransport) result.obj).setWebView(waiting);
        result.sendToTarget();
        return true;
    }

    private void hand(WebView from, String url) {
        if (popup != from || url.equals("about:blank")) return;
        closePopup();
        activity.open(url);
    }

    private void closePopup() {
        WebView old = popup;
        popup = null;
        // Not from inside its own callback. A view that's in no window never runs its own post().
        if (old != null) new Handler(Looper.getMainLooper()).post(old::destroy);
    }

    void close() {
        answer(null);
        microphoneAnswered(false);
        closePopup();
    }
}

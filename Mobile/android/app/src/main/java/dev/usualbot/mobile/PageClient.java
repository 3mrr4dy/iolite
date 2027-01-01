package dev.usualbot.mobile;

import android.graphics.Bitmap;
import android.net.http.SslError;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.SslErrorHandler;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import java.io.ByteArrayInputStream;
import java.util.Collections;

/** Keeps the page on the saved server, and tells the activity how loading went. */
final class PageClient extends WebViewClient {
    private final MainActivity activity;
    private final AddressRules server;
    /** Whether scanning is the only way to sign in, so the server's own sign-in page never shows. */
    private final boolean codeOnly;

    PageClient(MainActivity activity, AddressRules server, boolean codeOnly) {
        this.activity = activity;
        this.server = server;
        this.codeOnly = codeOnly;
    }

    @Override
    public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
        if (!activity.owns(view)) return true;
        String url = request.getUrl().toString();
        if (!request.isForMainFrame()) {
            // Attachments and sandboxed widgets. They stay inside the page's own content policy.
            boolean local = url.startsWith("about:") || url.startsWith("blob:") || url.startsWith("data:");
            return !local && !server.contains(url);
        }
        if (codeOnly && server.asksToSignIn(url)) {
            activity.signedOut();
            return true;
        }
        switch (server.destination(url)) {
            case APP:
                return false;
            case EXTERNAL:
                if (request.hasGesture() && !request.isRedirect()) activity.open(url);
                else activity.fail(activity.getString(
                        R.string.problem_redirect, request.getUrl().getHost(), server.origin), false);
                return true;
            default:
                return true;
        }
    }

    /** A form post skips the check above, so a foreign document is also stopped here. */
    @Override
    public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
        if (!request.isForMainFrame() || server.contains(request.getUrl().toString())) return null;
        return blocked();
    }

    static WebResourceResponse blocked() {
        return new WebResourceResponse("text/plain", "utf-8", 403, "Blocked", Collections.emptyMap(),
                new ByteArrayInputStream(new byte[0]));
    }

    @Override
    public void onPageStarted(WebView view, String url, Bitmap icon) {
        if (!activity.owns(view)) return;
        activity.started();
    }

    // Unlike onPageCommitVisible, this doesn't wait for the page to be drawn.
    @Override
    public void doUpdateVisitedHistory(WebView view, String url, boolean again) {
        if (!activity.owns(view)) return;
        // One the check above wasn't asked about.
        if (codeOnly && server.asksToSignIn(url)) activity.signedOut();
        else if (server.contains(url)) activity.arrived();
    }

    @Override
    public void onPageFinished(WebView view, String url) {
        if (!activity.owns(view)) return;
        if (server.contains(url)) activity.loaded(url);
    }

    @Override
    public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
        if (!activity.owns(view)) return;
        if (request.isForMainFrame()) activity.unreachable();
    }

    @Override
    public void onReceivedHttpError(WebView view, WebResourceRequest request, WebResourceResponse response) {
        if (!activity.owns(view)) return;
        if (!request.isForMainFrame() || !server.contains(request.getUrl().toString())) return;
        int status = response.getStatusCode();
        if (status == 401 && codeOnly) activity.signedOut();
        else if (status == 403) activity.refused();
        else if (status >= 500) activity.fail(activity.getString(R.string.problem_server, status), true);
    }

    @Override
    public void onReceivedSslError(WebView view, SslErrorHandler handler, SslError error) {
        handler.cancel();
        if (activity.owns(view) && activity.isLoading()) activity.fail(activity.getString(R.string.problem_certificate), false);
    }

    @Override
    public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
        if (!activity.owns(view)) return true;
        activity.crashed();
        return true;
    }
}

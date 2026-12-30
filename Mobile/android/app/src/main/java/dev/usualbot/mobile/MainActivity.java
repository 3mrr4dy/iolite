package dev.usualbot.mobile;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Insets;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.Icon;
import android.graphics.drawable.RippleDrawable;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.Uri;
import android.os.Bundle;
import android.os.SystemClock;
import android.text.InputType;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.webkit.CookieManager;
import android.webkit.WebSettings;
import android.webkit.WebStorage;
import android.webkit.WebView;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;
import java.util.List;

/**
 * The server's page in the system web view, with a setup screen before it and a problem screen over
 * it. The page has no JavaScript interface to the app.
 */
public final class MainActivity extends Activity {
    private static final String ADDRESS = "address";
    private static final String PATH = "path";
    private static final String RELOAD = "dev.usualbot.mobile.RELOAD";
    private static final String SERVER = "dev.usualbot.mobile.SERVER";
    // Survives a crash's new web view, not a new process.
    private static long lastCrash = -60_000;

    private SharedPreferences saved;
    private FrameLayout root;
    private ProgressBar spinner;
    /** The setup or problem screen, covering the page, or null. */
    private View panel;
    /** Whether {@link #panel} is setup, which nothing may replace while someone types. */
    private boolean editing;

    private AddressRules server;
    private WebView web;
    private PageChrome chrome;
    private FileSaver saver;
    private boolean failed;
    private boolean loading;

    private final ConnectivityManager.NetworkCallback network = new ConnectivityManager.NetworkCallback() {
        // Turning Tailscale on brings a new default network, so the page comes back by itself.
        @Override
        public void onAvailable(Network available) {
            runOnUiThread(() -> {
                if (failed && !editing) reload();
            });
        }
    };

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        saved = getSharedPreferences("server", MODE_PRIVATE);
        root = new FrameLayout(this);
        setContentView(root);
        // Keeps the page clear of the system bars, the camera cutout and the keyboard on every
        // version. Consumed, so the web view doesn't leave the same room again.
        getWindow().setDecorFitsSystemWindows(false);
        root.setOnApplyWindowInsetsListener((view, insets) -> {
            Insets room = insets.getInsets(
                    WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
            view.setPadding(room.left, room.top, room.right, room.bottom);
            return WindowInsets.CONSUMED;
        });
        boolean night = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        int light = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
        getWindow().getInsetsController().setSystemBarsAppearance(night ? 0 : light, light);

        spinner = new ProgressBar(this);
        spinner.setIndeterminateTintList(getColorStateList(R.color.accent));
        spinner.setContentDescription(getString(R.string.opening));
        root.addView(spinner, new FrameLayout.LayoutParams(dp(40), dp(40), Gravity.CENTER));
        spinner.setVisibility(View.GONE);
        boolean debuggable = (getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0;
        WebView.setWebContentsDebuggingEnabled(debuggable);
        addShortcuts();

        try {
            // Checked again on every start, so an edited preference can't widen what's allowed.
            server = AddressRules.parse(saved.getString(ADDRESS, ""));
            openServer();
            if (state == null) handle(getIntent());
        } catch (AddressRules.Refused none) {
            showSetup();
        }
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        handle(intent);
    }

    private void handle(Intent intent) {
        if (server == null) return;
        if (SERVER.equals(intent.getAction())) showSetup();
        else if (RELOAD.equals(intent.getAction())) reload();
    }

    // The page fills the screen, so these live on the app's icon: touch and hold it.
    private void addShortcuts() {
        getSystemService(ShortcutManager.class).setDynamicShortcuts(List.of(
                shortcut(RELOAD, R.string.shortcut_reload), shortcut(SERVER, R.string.shortcut_server)));
    }

    private ShortcutInfo shortcut(String action, int label) {
        return new ShortcutInfo.Builder(this, action)
                .setShortLabel(getString(label))
                .setIcon(Icon.createWithResource(this, R.mipmap.ic_launcher))
                .setIntent(new Intent(this, MainActivity.class).setAction(action))
                .build();
    }

    // Lifecycle

    @Override
    protected void onStart() {
        super.onStart();
        getSystemService(ConnectivityManager.class).registerDefaultNetworkCallback(network);
        if (web == null) return;
        web.onResume();
        if (failed) {
            if (!editing) reload();
        } else if (server.contains(web.getUrl())) {
            // A server that signs you in with a cookie answers 401 once it ends; loading the page
            // again lets that server show its own sign-in.
            web.evaluateJavascript("if (location.pathname !== '/login') fetch('/api/app', { cache: 'no-store' })"
                    + ".then((r) => { if (r.status === 401) location.reload() }, () => {})", null);
        }
    }

    @Override
    protected void onStop() {
        getSystemService(ConnectivityManager.class).unregisterNetworkCallback(network);
        if (web != null) {
            remember();
            web.onPause();
        }
        CookieManager.getInstance().flush();
        super.onStop();
    }

    @Override
    protected void onDestroy() {
        closeServer();
        super.onDestroy();
    }

    @Override
    @SuppressLint("GestureBackNavigation")
    public void onBackPressed() {
        if (editing && web != null) closeSetup();
        else if (panel == null && web != null && web.canGoBack()) web.goBack();
        else moveTaskToBack(true);
    }

    @Override
    protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (chrome == null) return;
        if (request == PageChrome.FILES) chrome.picked(result, data);
        else if (request == FileSaver.REQUEST) {
            saver.picked(result == RESULT_OK && data != null ? data.getData() : null);
        }
    }

    @Override
    public void onRequestPermissionsResult(int request, String[] names, int[] results) {
        super.onRequestPermissionsResult(request, names, results);
        if (request == PageChrome.MICROPHONE && chrome != null) {
            chrome.microphoneAnswered(results.length > 0 && results[0] == PackageManager.PERMISSION_GRANTED);
        }
    }

    // The page

    @SuppressLint("SetJavaScriptEnabled")
    private void openServer() {
        web = new WebView(this);
        web.setBackgroundColor(getColor(R.color.window));
        WebSettings settings = web.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setSupportMultipleWindows(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setGeolocationEnabled(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        chrome = new PageChrome(this, server);
        saver = new FileSaver(this, web, server);
        web.setWebViewClient(new PageClient(this, server));
        web.setWebChromeClient(chrome);
        web.setDownloadListener((url, agent, disposition, mime, length) -> saver.start(url, disposition, mime));
        root.addView(web, 0, fill());
        load();
    }

    private void closeServer() {
        if (web == null) return;
        saver.close();
        chrome.close();
        root.removeView(web);
        web.destroy();
        web = null;
        chrome = null;
        saver = null;
    }

    private void load() {
        failed = false;
        hidePanel();
        web.setVisibility(View.VISIBLE);
        loading = true;
        spinner.setVisibility(View.VISIBLE);
        web.loadUrl(server.origin + saved.getString(PATH, "/"));
    }

    private void reload() {
        if (web == null) return;
        if (failed || !server.contains(web.getUrl())) load();
        else web.reload();
    }

    /** Keeps which chat was open: only the path, and only a conversation's. */
    private void remember() {
        String url = web.getUrl();
        if (!server.contains(url)) return;
        String path = Uri.parse(url).getEncodedPath();
        if (path != null && path.startsWith("/g/")) saved.edit().putString(PATH, path).apply();
    }

    /** Our own pages show here, other sites in the browser. */
    void open(String url) {
        switch (server.destination(url)) {
            case APP:
                web.loadUrl(url);
                break;
            case EXTERNAL:
                try {
                    startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            .addCategory(Intent.CATEGORY_BROWSABLE));
                } catch (ActivityNotFoundException none) {
                    say(R.string.no_app);
                }
                break;
            default:
                break;
        }
    }

    void started() {
        loading = true;
        spinner.setVisibility(failed ? View.GONE : View.VISIBLE);
        // A file being saved came from the page that's leaving.
        saver.cancel();
    }

    boolean isLoading() {
        return loading;
    }

    void loaded() {
        loading = false;
        spinner.setVisibility(View.GONE);
        // Also called for a page that failed.
        if (failed) return;
        saver.install();
        remember();
    }

    void crashed() {
        boolean again = SystemClock.elapsedRealtime() - lastCrash < 30_000;
        lastCrash = SystemClock.elapsedRealtime();
        closeServer();
        openServer();
        if (again) {
            web.stopLoading();
            fail(getString(R.string.problem_crashed));
        }
    }

    // Problems

    void unreachable() {
        boolean offline = getSystemService(ConnectivityManager.class).getActiveNetwork() == null;
        // A certificate problem ends the load too, and has already said so.
        if (failed) return;
        fail(offline ? getString(R.string.problem_offline) : getString(R.string.problem_unreachable, server.origin));
    }

    void fail(String words) {
        failed = true;
        loading = false;
        spinner.setVisibility(View.GONE);
        web.setVisibility(View.INVISIBLE);
        if (editing) return;
        LinearLayout column = showPanel(R.drawable.io_disconnected);
        text(column, getString(R.string.problem_title), 24).setAccessibilityHeading(true);
        text(column, words, 16).setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        primaryButton(column, R.string.retry, this::reload);
        button(column, R.string.change_server, this::showSetup);
    }

    // Setup

    private void showSetup() {
        LinearLayout column = showPanel(R.mipmap.ic_launcher);
        editing = true;
        text(column, getString(R.string.connect_title), 28).setAccessibilityHeading(true);
        String about = getString(R.string.connect_about);
        text(column, server == null ? about : about + " " + getString(R.string.connect_change), 16);

        EditText field = new EditText(this);
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        field.setImeOptions(EditorInfo.IME_ACTION_GO);
        field.setSingleLine(true);
        field.setMinHeight(dp(48));
        // An address reads left to right in any language.
        field.setTextDirection(View.TEXT_DIRECTION_LTR);
        field.setHint(R.string.address_hint);
        field.setText(server == null ? "" : server.origin);
        TextView label = text(column, getString(R.string.address), 14);
        field.setId(View.generateViewId());
        label.setLabelFor(field.getId());
        column.addView(field, wide());

        field.setOnEditorActionListener((view, action, event) -> {
            if (action != EditorInfo.IME_ACTION_GO) return false;
            connect(field);
            return true;
        });
        primaryButton(column, R.string.connect, () -> connect(field));
        if (server != null) {
            button(column, R.string.cancel, () -> {
                hideKeyboard(field);
                closeSetup();
            });
        }
        text(column, getString(R.string.independent), 13);
    }

    /** Back to the page, or another try at one that failed. */
    private void closeSetup() {
        if (failed) reload();
        else hidePanel();
    }

    private void connect(EditText field) {
        AddressRules address;
        try {
            address = AddressRules.parse(field.getText().toString());
        } catch (AddressRules.Refused refused) {
            field.setError(getString(words(refused.problem)));
            return;
        }
        hideKeyboard(field);
        if (address.tailnet || (server != null && address.origin.equals(server.origin))) {
            use(address);
            return;
        }
        new AlertDialog.Builder(this)
                .setTitle(R.string.owner_title)
                .setMessage(getString(R.string.owner_about, address.origin))
                .setNegativeButton(R.string.cancel, null)
                .setPositiveButton(R.string.owner_yes, (dialog, which) -> use(address))
                .show();
    }

    private static int words(AddressRules.Problem problem) {
        switch (problem) {
            case EMPTY: return R.string.address_empty;
            case INSECURE: return R.string.address_insecure;
            case EXTRA: return R.string.address_extra;
            default: return R.string.address_invalid;
        }
    }

    private void use(AddressRules address) {
        if (server != null && address.origin.equals(server.origin)) {
            closeSetup();
            return;
        }
        if (server == null) {
            start(address);
            return;
        }
        // Forgets the last server's sign-in and everything its page kept.
        web.clearCache(true);
        closeServer();
        WebStorage.getInstance().deleteAllData();
        CookieManager.getInstance().removeAllCookies(removed -> {
            CookieManager.getInstance().flush();
            if (!isDestroyed()) start(address);
        });
    }

    private void start(AddressRules address) {
        saved.edit().clear().putString(ADDRESS, address.origin).apply();
        server = address;
        openServer();
    }

    // Views

    private LinearLayout showPanel(int picture) {
        hidePanel();
        LinearLayout column = new LinearLayout(this);
        column.setOrientation(LinearLayout.VERTICAL);
        column.setGravity(Gravity.CENTER_VERTICAL);
        column.setPadding(dp(24), dp(24), dp(24), dp(24));
        ImageView mark = new ImageView(this);
        mark.setImageResource(picture);
        mark.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        LinearLayout.LayoutParams frame = new LinearLayout.LayoutParams(dp(64), dp(64));
        frame.bottomMargin = dp(20);
        column.addView(mark, frame);
        ScrollView scroll = new ScrollView(this);
        // Keep the form readable when the device rotates or enters split screen.
        scroll.addOnLayoutChangeListener((v, l, t, r, b, oldL, oldT, oldR, oldB) -> {
            int gutter = Math.max(0, (r - l - dp(480)) / 2);
            v.setPadding(gutter, 0, gutter, 0);
        });
        scroll.setBackgroundColor(getColor(R.color.window));
        scroll.setFillViewport(true);
        // Touches stay off the page underneath.
        scroll.setClickable(true);
        scroll.addView(column);
        if (web != null) web.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        panel = scroll;
        root.addView(scroll, fill());
        return column;
    }

    private void hidePanel() {
        if (panel != null) root.removeView(panel);
        panel = null;
        editing = false;
        if (web != null) web.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_AUTO);
    }

    private TextView text(LinearLayout column, String words, int size) {
        TextView view = new TextView(this);
        view.setText(words);
        view.setTextSize(TypedValue.COMPLEX_UNIT_SP, size);
        view.setPadding(0, 0, 0, dp(16));
        column.addView(view, wide());
        return view;
    }

    private Button button(LinearLayout column, int label, Runnable action) {
        Button button = new Button(this, null, android.R.attr.borderlessButtonStyle);
        button.setText(label);
        button.setTextColor(getColor(R.color.accent));
        button.setAllCaps(false);
        button.setMinHeight(dp(48));
        button.setOnClickListener(view -> action.run());
        column.addView(button, wide());
        return button;
    }

    private void primaryButton(LinearLayout column, int label, Runnable action) {
        Button button = button(column, label, action);
        int foreground = getColor(R.color.on_accent);
        button.setTextColor(foreground);
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(getColor(R.color.accent));
        shape.setCornerRadius(dp(24));
        ColorStateList ripple = ColorStateList.valueOf((foreground & 0x00ffffff) | 0x30000000);
        button.setBackgroundTintList(null);
        button.setBackground(new RippleDrawable(ripple, shape, null));
        LinearLayout.LayoutParams layout = wide();
        layout.setMargins(0, dp(16), 0, dp(12));
        button.setLayoutParams(layout);
    }

    void say(int words) {
        Toast.makeText(this, words, Toast.LENGTH_SHORT).show();
    }

    private void hideKeyboard(View from) {
        ((InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE))
                .hideSoftInputFromWindow(from.getWindowToken(), 0);
    }

    private int dp(int size) {
        return Math.round(size * getResources().getDisplayMetrics().density);
    }

    private static FrameLayout.LayoutParams fill() {
        return new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
    }

    private static LinearLayout.LayoutParams wide() {
        return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
    }
}

package dev.usualbot.mobile;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.content.res.Configuration;
import android.graphics.Insets;
import android.graphics.drawable.Icon;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.text.InputType;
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
import android.widget.ProgressBar;
import android.widget.TextView;
import android.widget.Toast;
import java.net.HttpURLConnection;
import java.util.List;

/**
 * The server's page in the system web view, with a setup screen before it and a problem screen over
 * it. The page has no JavaScript interface to the app.
 */
public final class MainActivity extends Activity {
    private static final String ADDRESS = "address";
    private static final String NEEDS_SCAN = "needsScan";
    private static final String PATH = "path";
    private static final String RELOAD = "dev.usualbot.mobile.RELOAD";
    private static final String SERVER = "dev.usualbot.mobile.SERVER";
    private static final String SCAN = "dev.usualbot.mobile.SCAN";
    private static final String TAILSCALE = "com.tailscale.ipn";
    /** Seconds before each try at a server that didn't answer. The last one repeats. */
    private static final int[] RETRIES = {3, 6, 12, 30};
    /** How long a page may take to start arriving. The web view's own limit is minutes. */
    private static final int PATIENCE = 25;
    // Survives a crash's new web view, not a new process.
    private static long lastCrash = -60_000;

    private SharedPreferences saved;
    private FrameLayout root;
    private ProgressBar spinner;
    /** Offered under the server's own sign-in page, or null. */
    private Button scanBar;
    /** The setup, connecting or problem screen, covering the page, or null. */
    private Panel panel;
    /** Whether {@link #panel} is setup or connecting, which a page that loads or fails can't replace. */
    private boolean editing;
    private boolean scanning;
    private boolean installing;
    /** The code being traded for a sign-in, or null. An answer for any other one is dropped. */
    private SetupCode pairing;

    private AddressRules server;
    private WebView web;
    private PageChrome chrome;
    private FileSaver saver;
    private boolean failed;
    private boolean loading;
    /** What the problem screen says, so a try that ends the same way leaves it alone. */
    private String problem;
    private int tries;
    /** After a new sign-in, Back mustn't return to the server's sign-in page. */
    private boolean forgetHistory;

    private final Handler clock = new Handler(Looper.getMainLooper());
    private final Runnable retry = () -> {
        if (failed && !editing) load(true);
    };
    private final Runnable giveUp = () -> {
        if (web == null || !loading) return;
        // In this order: stopping also reports the page as finished.
        unreachable();
        web.stopLoading();
    };

    private final ConnectivityManager.NetworkCallback network = new ConnectivityManager.NetworkCallback() {
        // Turning Tailscale on brings a new default network, so the page comes back by itself.
        @Override
        public void onAvailable(Network available) {
            runOnUiThread(() -> {
                if (web == null) return;
                // The page reconnects its live chat on this too.
                web.setNetworkAvailable(true);
                tries = 0;
                if (failed && !editing) load(true);
            });
        }

        @Override
        public void onLost(Network lost) {
            runOnUiThread(() -> {
                if (web != null) web.setNetworkAvailable(false);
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
        spinner.setContentDescription(getString(R.string.opening));
        spinner.setIndeterminateTintList(getColorStateList(R.color.accent));
        root.addView(spinner, new FrameLayout.LayoutParams(dp(40), dp(40), Gravity.CENTER));
        spinner.setVisibility(View.GONE);
        // Off even in the debug build, which is the one people install: it would open the signed-in page
        // to any computer this phone allows over USB.
        WebView.setWebContentsDebuggingEnabled(false);
        addShortcuts();

        try {
            // Checked again on every start, so an edited preference can't widen what's allowed.
            server = AddressRules.parse(saved.getString(ADDRESS, ""));
            if (saved.getBoolean(NEEDS_SCAN, false)) showSignedOut();
            else openServer();
        } catch (AddressRules.Refused none) {
            showSetup();
        }
        // Not again when Android brings the app back from Recents.
        boolean old = (getIntent().getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0;
        if (state == null && !old) handle(getIntent());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        handle(intent);
    }

    private void handle(Intent intent) {
        if (installing) return;
        if (SCAN.equals(intent.getAction())) scan();
        if (server == null || pairing != null) return;
        if (SERVER.equals(intent.getAction())) showSetup();
        else if (RELOAD.equals(intent.getAction())) reload();
    }

    // The page fills the screen, so these live on the app's icon: touch and hold it.
    private void addShortcuts() {
        getSystemService(ShortcutManager.class).setDynamicShortcuts(List.of(
                shortcut(SCAN, R.string.scan),
                shortcut(RELOAD, R.string.shortcut_reload),
                shortcut(SERVER, R.string.shortcut_server)));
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
        web.setNetworkAvailable(getSystemService(ConnectivityManager.class).getActiveNetwork() != null);
        if (failed) {
            if (!editing) load(true);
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
        clock.removeCallbacks(retry);
        if (web != null) {
            remember();
            web.onPause();
        }
        CookieManager.getInstance().flush();
        super.onStop();
    }

    @Override
    protected void onDestroy() {
        pairing = null;
        closeServer();
        super.onDestroy();
    }

    @Override
    @SuppressLint("GestureBackNavigation")
    public void onBackPressed() {
        if (installing) return;
        if (pairing != null) stopPairing();
        else if (editing && server != null) closeSetup();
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
        web.setWebViewClient(new PageClient(this, server, codeOnly()));
        web.setWebChromeClient(chrome);
        web.setDownloadListener((url, agent, disposition, mime, length) -> saver.start(url, disposition, mime));
        root.addView(web, 0, fill());
        covered(panel != null);
        load(false);
    }

    boolean owns(WebView view) {
        return web == view;
    }

    private void closeServer() {
        if (web == null) return;
        clock.removeCallbacks(retry);
        clock.removeCallbacks(giveUp);
        showScanBar(false);
        saver.close();
        chrome.close();
        WebView previous = web;
        web = null;
        root.removeView(previous);
        // A navigation callback can end a session. Leave the callback before destroying its view.
        clock.post(previous::destroy);
        chrome = null;
        saver = null;
    }

    /** Opens the last chat. Quietly keeps the problem on screen until the page is really back. */
    private void load(boolean quietly) {
        if (web == null) return;
        failed = false;
        clock.removeCallbacks(retry);
        showScanBar(false);
        if (!quietly) {
            if (!editing) hidePanel();
            web.setVisibility(View.VISIBLE);
        }
        waitForPage();
        web.loadUrl(server.origin + saved.getString(PATH, "/"));
    }

    private void reload() {
        if (web == null) return;
        if (failed || !server.contains(web.getUrl())) {
            tries = 0;
            load(false);
        } else {
            waitForPage();
            web.reload();
        }
    }

    private void waitForPage() {
        loading = true;
        spinner.setVisibility(View.VISIBLE);
        clock.removeCallbacks(giveUp);
        clock.postDelayed(giveUp, PATIENCE * 1000L);
    }

    /** The server answered, however long the rest takes. */
    void arrived() {
        clock.removeCallbacks(giveUp);
    }

    /** Keeps which chat was open: only the path, and only a conversation's. */
    private void remember() {
        // A rejected navigation can leave the old URL in the hidden WebView until a new scan.
        if (failed || loading || forgetHistory) return;
        String url = web.getUrl();
        if (!server.contains(url)) return;
        String path = Uri.parse(url).getEncodedPath();
        if (path != null && path.startsWith("/g/")) saved.edit().putString(PATH, path).apply();
    }

    /** Our own pages show here, other sites in the browser. */
    void open(String url) {
        if (web == null) return;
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

    void loaded(String url) {
        loading = false;
        clock.removeCallbacks(giveUp);
        spinner.setVisibility(View.GONE);
        // Also called for a page that failed.
        if (failed) return;
        tries = 0;
        if (!editing) hidePanel();
        web.setVisibility(View.VISIBLE);
        boolean login = "/login".equals(Uri.parse(url).getPath());
        if (login) forgetChat();
        if (forgetHistory) web.clearHistory();
        forgetHistory = false;
        showScanBar(login);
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
            fail(getString(R.string.problem_crashed), false);
        }
    }

    // Problems

    void unreachable() {
        boolean offline = getSystemService(ConnectivityManager.class).getActiveNetwork() == null;
        // A certificate problem ends the load too, and has already said so.
        if (failed) return;
        String words = offline
                ? getString(R.string.problem_offline)
                : getString(server.tailnet ? R.string.problem_unreachable : R.string.problem_unreachable_public,
                        server.origin);
        fail(words, true);
    }

    void refused() {
        fail(getString(server.tailnet ? R.string.problem_refused : R.string.problem_refused_public), false);
    }

    private void forgetChat() {
        saved.edit().remove(PATH).apply();
        CookieManager.getInstance().flush();
        forgetHistory = true;
    }

    /** The server wants a new sign-in, and here that takes a code. */
    void signedOut() {
        saved.edit().putBoolean(NEEDS_SCAN, true).apply();
        forgetChat();
        closeServer();
        spinner.setVisibility(View.GONE);
        if (!editing) showSignedOut();
    }

    private void showSignedOut() {
        Panel column = showPanel(R.drawable.io_disconnected);
        column.title(R.string.signed_out_title, 24);
        column.text(getString(R.string.signed_out_about), 16)
                .setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        column.primary(R.string.scan, this::scan);
        column.button(R.string.change_server, this::showSetup);
    }

    /** Whether this is the public server, which has no password sign-in. */
    private boolean codeOnly() {
        return server != null && server.isHost(BuildConfig.PAIR_HOST);
    }

    /** {@code passing}: worth trying again without being asked. */
    void fail(String words, boolean passing) {
        failed = true;
        loading = false;
        clock.removeCallbacks(giveUp);
        clock.removeCallbacks(retry);
        spinner.setVisibility(View.GONE);
        web.setVisibility(View.INVISIBLE);
        showScanBar(false);
        if (passing) clock.postDelayed(retry, RETRIES[Math.min(tries++, RETRIES.length - 1)] * 1000L);
        if (editing || (panel != null && words.equals(problem))) return;
        Panel column = showPanel(R.drawable.io_disconnected);
        problem = words;
        column.title(R.string.problem_title, 24);
        column.text(words, 16).setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        column.primary(R.string.retry, this::reload);
        column.button(R.string.scan, this::scan);
        Intent tailscale = server.tailnet && passing ? getPackageManager().getLaunchIntentForPackage(TAILSCALE) : null;
        if (tailscale != null) column.button(R.string.open_tailscale, () -> startActivity(tailscale));
        column.button(R.string.change_server, this::showSetup);
    }

    // Setup

    private void showSetup() {
        Scanner.prepare(this);
        Panel column = showPanel(R.mipmap.ic_launcher);
        editing = true;
        column.title(server == null ? R.string.connect_title : R.string.connect_again, 28);
        String about = getString(R.string.connect_about);
        boolean tailscale = server == null ? BuildConfig.PAIR_HOST.isEmpty() : server.tailnet;
        if (tailscale) about += " " + getString(R.string.connect_tailscale);
        if (server != null) about += " " + getString(R.string.connect_change);
        column.text(about, 16);
        column.primary(R.string.scan, this::scan);
        column.text(getString(R.string.scan_where), 14);

        Button type = column.button(R.string.type_address, () -> {});
        View form = column.group();
        form.setVisibility(View.GONE);
        EditText field = new EditText(this);
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        field.setImeOptions(EditorInfo.IME_ACTION_GO);
        field.setSingleLine(true);
        field.setMinHeight(dp(48));
        // An address reads left to right in any language.
        field.setTextDirection(View.TEXT_DIRECTION_LTR);
        field.setHint(R.string.address_hint);
        field.setText(server == null ? "" : server.origin);
        // Android would keep what's typed with the app's saved state.
        field.setSaveEnabled(false);
        TextView label = column.text(getString(R.string.address), 14);
        field.setId(View.generateViewId());
        label.setLabelFor(field.getId());
        column.add(field);

        field.setOnEditorActionListener((view, action, event) -> {
            if (action != EditorInfo.IME_ACTION_GO) return false;
            connect(field);
            return true;
        });
        column.button(R.string.connect, () -> connect(field));
        column.endGroup();
        if (server != null) column.button(R.string.cancel, this::closeSetup);
        column.text(getString(R.string.independent), 13);
        type.setOnClickListener(view -> {
            type.setVisibility(View.GONE);
            form.setVisibility(View.VISIBLE);
            field.requestFocus();
            ((InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE)).showSoftInput(field, 0);
        });
    }

    /** Back to the page, or another try at one that failed. */
    private void closeSetup() {
        hideKeyboard(root);
        hidePanel();
        if (web == null) showSignedOut();
        else if (failed) reload();
    }

    private void connect(EditText field) {
        if (field.getText().toString().contains(SetupCode.MARK)) {
            // A sign-in code belongs in the scanner, not in a text field.
            field.setText("");
            field.setError(getString(R.string.address_code));
            return;
        }
        AddressRules address;
        try {
            address = AddressRules.parse(field.getText().toString());
        } catch (AddressRules.Refused refused) {
            field.setError(getString(words(refused.problem)));
            return;
        }
        if (address.isHost(BuildConfig.PAIR_HOST) && !codeOnly()) {
            field.setError(getString(R.string.address_scan));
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
        if (server != null && address.origin.equals(server.origin)) closeSetup();
        else move(address, List.of());
    }

    /** Opens {@code address} with the sign-in it gave, if any. */
    private void move(AddressRules address, List<String> cookies) {
        if (installing) return;
        installing = true;
        boolean switching = server != null && !address.origin.equals(server.origin);
        if (switching && web != null) web.clearCache(true);
        // Don't run a previous document with a new user's cookies. Keep same-server drafts for
        // the page to match against the signed-in account, but never reopen the last chat by URL.
        closeServer();
        if (switching) WebStorage.getInstance().deleteAllData();
        server = address;
        saved.edit().clear().putString(ADDRESS, address.origin).putBoolean(NEEDS_SCAN, true).apply();
        Panel column = showPanel(R.mipmap.ic_launcher);
        column.title(R.string.opening, 24);
        CookieManager jar = CookieManager.getInstance();
        jar.removeAllCookies(removed -> {
            if (isDestroyed()) return;
            SessionCookies.install(cookies, (cookie, reply) -> {
                if (!isDestroyed()) jar.setCookie(address.origin + "/", cookie, reply::accept);
            }, ok -> {
                if (isDestroyed()) return;
                if (ok) {
                    jar.flush();
                    installing = false;
                    start(address);
                } else {
                    jar.removeAllCookies(ignored -> {
                        if (isDestroyed()) return;
                        jar.flush();
                        installing = false;
                        showSignedOut();
                        scanProblem(R.string.pair_not_saved, null);
                    });
                }
            });
        });
    }

    private void start(AddressRules address) {
        saved.edit().clear().putString(ADDRESS, address.origin).apply();
        server = address;
        tries = 0;
        forgetHistory = false;
        hidePanel();
        openServer();
    }

    // Scanning

    private void scan() {
        if (installing || scanning || pairing != null) return;
        scanning = true;
        hideKeyboard(root);
        Scanner.scan(this, new Scanner.Listener() {
            @Override
            public void read(String text) {
                scanning = false;
                if (!isDestroyed()) scanned(SetupCode.forScan(text, BuildConfig.PAIR_HOST));
            }

            @Override
            public void cancelled() {
                scanning = false;
            }

            @Override
            public void failed(int words) {
                scanning = false;
                if (!isDestroyed()) scanProblem(words, null);
            }
        });
    }

    private void scanned(SetupCode code) {
        if (code == null) {
            scanProblem(R.string.code_wrong, null);
        } else if (server == null && !code.address.tailnet && BuildConfig.PAIR_HOST.isEmpty()) {
            new AlertDialog.Builder(this)
                    .setTitle(R.string.owner_title)
                    .setMessage(getString(R.string.owner_about, code.address.origin))
                    .setNegativeButton(R.string.cancel, null)
                    .setPositiveButton(R.string.owner_yes, (dialog, which) -> accept(code))
                    .show();
        } else if (server == null || code.address.origin.equals(server.origin)) {
            accept(code);
        } else {
            // Asked before the code is used, so Cancel changes nothing.
            new AlertDialog.Builder(this)
                    .setTitle(R.string.change_title)
                    .setMessage(getString(R.string.change_about, code.address.origin))
                    .setNegativeButton(R.string.cancel, null)
                    .setPositiveButton(R.string.change_server, (dialog, which) -> accept(code))
                    .show();
        }
    }

    private void accept(SetupCode code) {
        if (code.secret == null) {
            use(code.address);
            return;
        }
        Panel column = showPanel(R.mipmap.ic_launcher);
        editing = true;
        pairing = code;
        column.title(R.string.pairing_title, 24);
        column.text(getString(R.string.pairing_about, code.address.origin), 16)
                .setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        ProgressBar busy = new ProgressBar(this);
        busy.setIndeterminateTintList(getColorStateList(R.color.accent));
        column.add(busy);
        column.button(R.string.cancel, this::stopPairing);
        new Thread(() -> {
            PairClient.Result result = PairClient.exchange(code, url -> (HttpURLConnection) url.openConnection());
            runOnUiThread(() -> paired(code, result));
        }, "pair").start();
    }

    private void paired(SetupCode code, PairClient.Result result) {
        if (pairing != code) return;
        if (result.problem == null) {
            pairing = null;
            move(code.address, result.cookies);
            return;
        }
        stopPairing();
        boolean byHand = result.problem == PairClient.Problem.UNSUPPORTED && code.address.tailnet;
        scanProblem(words(result.problem, code.address.tailnet), byHand ? code.address : null);
    }

    /** Back to where the scan started. */
    private void stopPairing() {
        pairing = null;
        if (server == null) showSetup();
        else closeSetup();
    }

    /** {@code byHand}: a server whose own sign-in page is the way in, or null. */
    private void scanProblem(int words, AddressRules byHand) {
        AlertDialog.Builder dialog = new AlertDialog.Builder(this)
                .setTitle(R.string.scan_problem)
                .setMessage(words)
                .setNegativeButton(R.string.close, null)
                .setPositiveButton(R.string.scan_again, (shown, which) -> scan());
        if (byHand != null) dialog.setNeutralButton(R.string.sign_in_page, (shown, which) -> use(byHand));
        dialog.show();
    }

    private static int words(PairClient.Problem problem, boolean tailnet) {
        switch (problem) {
            case EXPIRED: return R.string.pair_expired;
            case BUSY: return R.string.pair_busy;
            case REFUSED: return tailnet ? R.string.problem_refused : R.string.problem_refused_public;
            case UNSUPPORTED: return tailnet ? R.string.pair_unsupported : R.string.pair_unsupported_public;
            case UNREACHABLE: return tailnet ? R.string.pair_unreachable : R.string.pair_unreachable_public;
            case CERTIFICATE: return R.string.problem_certificate;
            default: return R.string.pair_server;
        }
    }

    /** A way back in without a password, under the server's sign-in page rather than over it. */
    private void showScanBar(boolean show) {
        if (show == (scanBar != null) || web == null) return;
        FrameLayout.LayoutParams page = fill();
        if (show) {
            scanBar = new Button(this);
            scanBar.setText(R.string.scan_sign_in);
            Panel.fill(this, scanBar);
            scanBar.setOnClickListener(view -> scan());
            FrameLayout.LayoutParams bar = new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM);
            bar.setMargins(dp(24), dp(8), dp(24), dp(8));
            scanBar.setMinHeight(dp(48));
            root.addView(scanBar, 1, bar);
            page.bottomMargin = dp(72);
        } else {
            root.removeView(scanBar);
            scanBar = null;
        }
        web.setLayoutParams(page);
        covered(panel != null);
    }

    // Views

    private Panel showPanel(int icon) {
        hidePanel();
        covered(true);
        panel = new Panel(this, icon);
        root.addView(panel.view, fill());
        return panel;
    }

    private void hidePanel() {
        if (panel != null) root.removeView(panel.view);
        panel = null;
        problem = null;
        editing = false;
        covered(false);
    }

    /** Keeps TalkBack off what's under a panel. */
    private void covered(boolean covered) {
        int mode = covered ? View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS : View.IMPORTANT_FOR_ACCESSIBILITY_AUTO;
        if (web != null) web.setImportantForAccessibility(mode);
        if (scanBar != null) scanBar.setImportantForAccessibility(mode);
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
}

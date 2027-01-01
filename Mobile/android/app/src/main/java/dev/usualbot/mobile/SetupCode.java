package dev.usualbot.mobile;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * What a scanned QR holds: the server, and perhaps a single-use sign-in code after
 * {@code /#iolite-pair=}. The code is split off here and only {@link PairClient} may read it. It
 * never goes into an address, a view, a saved preference, a log or the clipboard.
 */
final class SetupCode {
    static final String MARK = "#iolite-pair=";
    private static final Pattern PAIR =
            Pattern.compile("(https://[a-z0-9.-]{1,253})/" + MARK + "([A-Za-z0-9_-]{43})");

    final AddressRules address;
    /** Null for a code that only names the server, where sign-in happens in the page. */
    final String secret;

    private SetupCode(AddressRules address, String secret) {
        this.address = address;
        this.secret = secret;
    }

    /**
     * Null for anything iolite didn't draw, down to a stray space, port or parameter. Sign-in codes are
     * taken for Tailscale names and for {@code pairHost}, the one public server this app was built for,
     * if any. That one has no other way in, so a code with only its address is no use.
     */
    // Only the scanner can propose a new public host. MainActivity shows its exact origin
    // before exchange. A host-specific build never falls back to trusting a different name.
    static SetupCode forScan(String text, String pairHost) {
        SetupCode known = parse(text, pairHost);
        if (known != null || !pairHost.isEmpty() || text == null || text.length() > 400) return known;
        Matcher pair = PAIR.matcher(text);
        if (!pair.matches()) return null;
        String name = pair.group(1).substring(8);
        if (!name.matches(".+[.][a-z][a-z0-9-]*") || name.endsWith(".local") || name.endsWith(".internal")) return null;
        return parse(text, name);
    }

    static SetupCode parse(String text, String pairHost) {
        if (text == null || text.length() > 400) return null;
        Matcher pair = PAIR.matcher(text);
        boolean signsIn = pair.matches();
        String origin = signsIn ? pair.group(1) : text;
        try {
            AddressRules address = AddressRules.parse(origin);
            boolean exact = address.origin.equals(origin) && origin.indexOf(':', 8) < 0;
            boolean known = address.tailnet || (signsIn && address.isHost(pairHost));
            return exact && known ? new SetupCode(address, signsIn ? pair.group(2) : null) : null;
        } catch (AddressRules.Refused refused) {
            return null;
        }
    }

    @Override
    public String toString() {
        return secret == null ? "SetupCode" : "SetupCode (signs in)";
    }
}

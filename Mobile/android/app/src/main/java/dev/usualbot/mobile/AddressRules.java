package dev.usualbot.mobile;

import java.util.Locale;

/**
 * The one server this app talks to, as an exact origin: https://host or https://host:port. The
 * Android copy of ServerAddress.swift; shared/rules.tsv keeps the two the same.
 */
final class AddressRules {
    enum Problem { EMPTY, INSECURE, EXTRA, INVALID }

    enum Destination { APP, EXTERNAL, BLOCKED }

    static final class Refused extends Exception {
        final Problem problem;

        Refused(Problem problem) {
            super(problem.name());
            this.problem = problem;
        }
    }

    final String origin;
    /** host.tailnet.ts.net. Any other name needs the owner to confirm it's theirs. */
    final boolean tailnet;

    private AddressRules(String origin, boolean tailnet) {
        this.origin = origin;
        this.tailnet = tailnet;
    }

    static AddressRules parse(String typed) throws Refused {
        String text = typed.trim().toLowerCase(Locale.ROOT);
        if (text.isEmpty()) throw new Refused(Problem.EMPTY);
        if (text.startsWith("http://")) throw new Refused(Problem.INSECURE);
        if (text.startsWith("https://")) text = text.substring(8);
        if (text.endsWith("/")) text = text.substring(0, text.length() - 1);
        if (firstOf(text, "/\\?#@") < text.length()) throw new Refused(Problem.EXTRA);

        String[] parts = text.split(":", -1);
        if (parts.length > 2) throw new Refused(Problem.INVALID);
        String port = "";
        if (parts.length == 2) {
            if (!parts[1].matches("[0-9]{1,5}")) throw new Refused(Problem.INVALID);
            int number = Integer.parseInt(parts[1]);
            if (number < 1 || number > 65535) throw new Refused(Problem.INVALID);
            if (number != 443) port = ":" + number;
        }

        String host = parts[0];
        String[] labels = host.split("\\.", -1);
        if (host.length() > 253 || labels.length < 2) throw new Refused(Problem.INVALID);
        for (String label : labels) {
            if (!label.matches("[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?")) throw new Refused(Problem.INVALID);
        }
        // A numeric last label is an IP address, which has no certificate to check.
        String last = labels[labels.length - 1];
        if (!last.matches(".*[a-z].*") || last.equals("localhost")) throw new Refused(Problem.INVALID);
        boolean underTailscale = host.equals("ts.net") || host.endsWith(".ts.net");
        boolean tailnet = underTailscale && labels.length == 4;
        if (underTailscale && !tailnet) throw new Refused(Problem.INVALID);
        return new AddressRules("https://" + host + port, tailnet);
    }

    /**
     * The web view hands over canonical addresses (lowercase host, no default port, a slash after
     * it), so comparing the text up to that slash is exact and can't disagree with a second parser.
     */
    boolean contains(String url) {
        return url != null && url.startsWith(origin + "/");
    }

    /** Whether this is {@code host} itself, on the usual port. Never for an empty one. */
    boolean isHost(String host) {
        return !host.isEmpty() && origin.equals("https://" + host);
    }

    /** Whether {@code url} is this server's own sign-in, which asks for a password. */
    boolean asksToSignIn(String url) {
        if (!contains(url)) return false;
        String path = url.substring(origin.length());
        path = path.substring(0, firstOf(path, "?#"));
        return path.equals("/login") || path.startsWith("/login/") || path.startsWith("/auth/");
    }

    Destination destination(String url) {
        // A link holding a sign-in code opens nowhere, not even in the page.
        if (url == null || url.contains(SetupCode.MARK)) return Destination.BLOCKED;
        if (contains(url)) return Destination.APP;
        String lower = url.toLowerCase(Locale.ROOT);
        if (lower.startsWith("mailto:") || lower.startsWith("tel:")) return Destination.EXTERNAL;
        String rest;
        if (lower.startsWith("https://")) rest = lower.substring(8);
        else if (lower.startsWith("http://")) rest = lower.substring(7);
        else return Destination.BLOCKED;
        String authority = rest.substring(0, firstOf(rest, "/\\?#"));
        // "https://bank.example@evil.example" reads as one site and opens another.
        return authority.isEmpty() || authority.contains("@") ? Destination.BLOCKED : Destination.EXTERNAL;
    }

    private static int firstOf(String text, String characters) {
        for (int at = 0; at < text.length(); at++) {
            if (characters.indexOf(text.charAt(at)) >= 0) return at;
        }
        return text.length();
    }
}

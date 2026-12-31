package dev.usualbot.mobile;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpRetryException;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Pattern;
import javax.net.ssl.SSLHandshakeException;
import javax.net.ssl.SSLPeerUnverifiedException;

/**
 * Trades a scanned code for the server's sign-in cookies, outside the web view, so the page never
 * sees the code. Certificates are checked by the system as usual.
 */
final class PairClient {
    static final String PATH = "/auth/iolite/pair";

    enum Problem { EXPIRED, BUSY, REFUSED, UNSUPPORTED, UNREACHABLE, CERTIFICATE, SERVER }

    interface Opener {
        HttpURLConnection open(URL url) throws IOException;
    }

    static final class Result {
        /** Null once signed in. */
        final Problem problem;
        /** {@code Set-Cookie} values for the server's origin. */
        final List<String> cookies;

        private Result(Problem problem, List<String> cookies) {
            this.problem = problem;
            this.cookies = cookies;
        }

        static Result of(Problem problem) {
            return new Result(problem, List.of());
        }
    }

    private static final int LONGEST_ANSWER = 4096;
    private static final Pattern OK = Pattern.compile("\\{.*\"ok\"\\s*:\\s*true\\s*[,}].*", Pattern.DOTALL);

    private PairClient() {}

    /** Blocks, so call it off the main thread. */
    static Result exchange(SetupCode code, Opener opener) {
        HttpURLConnection connection = null;
        try {
            // The code's alphabet needs no escaping in JSON.
            byte[] body = ("{\"code\":\"" + code.secret + "\"}").getBytes(StandardCharsets.US_ASCII);
            connection = opener.open(new URL(code.address.origin + PATH));
            connection.setRequestMethod("POST");
            connection.setInstanceFollowRedirects(false);
            connection.setUseCaches(false);
            connection.setConnectTimeout(15_000);
            connection.setReadTimeout(20_000);
            // No Origin or Referer: the server tells its own apps from web pages by that.
            connection.setRequestProperty("Content-Type", "application/json");
            connection.setRequestProperty("Accept", "application/json");
            connection.setRequestProperty("User-Agent", "iolite-android");
            connection.setRequestProperty("Connection", "close");
            connection.setDoOutput(true);
            // A streamed body also stops the system quietly sending a single-use code twice.
            connection.setFixedLengthStreamingMode(body.length);
            try (OutputStream out = connection.getOutputStream()) {
                out.write(body);
            }
            int status = connection.getResponseCode();
            if (status != 200) return Result.of(problem(status));
            return answer(connection.getContentType(), read(connection), cookies(connection));
        } catch (HttpRetryException asked) {
            return Result.of(problem(asked.responseCode()));
        } catch (SSLHandshakeException | SSLPeerUnverifiedException untrusted) {
            return Result.of(Problem.CERTIFICATE);
        } catch (IOException unreachable) {
            return Result.of(Problem.UNREACHABLE);
        } finally {
            if (connection != null) connection.disconnect();
        }
    }

    private static Problem problem(int status) {
        switch (status) {
            case 401: return Problem.EXPIRED;
            case 403: return Problem.REFUSED;
            case 404:
            case 405: return Problem.UNSUPPORTED;
            case 429: return Problem.BUSY;
            // Redirects too: the code is for this server only.
            default: return Problem.SERVER;
        }
    }

    private static Result answer(String type, String body, List<String> headers) {
        boolean json = type != null && type.toLowerCase(Locale.ROOT).split(";")[0].trim().equals("application/json");
        if (!json || body == null || !OK.matcher(body.trim()).matches()) return Result.of(Problem.SERVER);
        List<String> cookies = new ArrayList<>();
        boolean signedIn = false;
        for (String header : headers) {
            String cookie = guarded(header);
            if (cookie == null) return Result.of(Problem.SERVER);
            cookies.add(cookie);
            // One with no value only clears an older cookie.
            String value = cookie.substring(cookie.indexOf('=') + 1, cookie.indexOf(';')).trim();
            signedIn |= !value.isEmpty() && !value.equals("\"\"");
        }
        return signedIn ? new Result(null, cookies) : Result.of(Problem.SERVER);
    }

    /** A cookie this server alone gets, over https, that the page's scripts can't read. */
    private static String guarded(String header) {
        String[] parts = header.split(";", -1);
        if (parts[0].indexOf('=') < 1) return null;
        boolean secure = false;
        boolean hidden = false;
        for (int at = 1; at < parts.length; at++) {
            String name = parts[at].split("=", 2)[0].trim().toLowerCase(Locale.ROOT);
            if (name.equals("domain")) return null;
            secure |= name.equals("secure");
            hidden |= name.equals("httponly");
        }
        return header + (secure ? "" : "; Secure") + (hidden ? "" : "; HttpOnly");
    }

    private static List<String> cookies(HttpURLConnection connection) {
        List<String> found = new ArrayList<>();
        for (Map.Entry<String, List<String>> header : connection.getHeaderFields().entrySet()) {
            // The status line has a null name.
            if ("set-cookie".equalsIgnoreCase(header.getKey())) found.addAll(header.getValue());
        }
        return found;
    }

    /** The answer, or null when it's longer than one could be. */
    private static String read(HttpURLConnection connection) throws IOException {
        try (InputStream in = connection.getInputStream()) {
            ByteArrayOutputStream text = new ByteArrayOutputStream();
            byte[] part = new byte[1024];
            for (int count; (count = in.read(part)) > 0; ) {
                text.write(part, 0, count);
                if (text.size() > LONGEST_ANSWER) return null;
            }
            return new String(text.toByteArray(), StandardCharsets.UTF_8);
        }
    }
}

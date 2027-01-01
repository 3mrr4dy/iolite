package dev.usualbot.mobile;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpRetryException;
import java.net.HttpURLConnection;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import javax.net.ssl.SSLHandshakeException;
import org.junit.Test;

public class PairClientTest {
    private static final String SECRET = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNO-_";
    private static final String COOKIE = "hermes_session_at=token; Path=/; Secure; HttpOnly; SameSite=Lax";

    /** A server that gives one answer and keeps what it was asked. */
    private static final class Server extends HttpURLConnection {
        final ByteArrayOutputStream sent = new ByteArrayOutputStream();
        final Map<String, String> asked = new LinkedHashMap<>();
        URL opened;
        int opens;
        String host = "bot.example.ts.net";
        int status = 200;
        String type = "application/json";
        String body = "{\"ok\":true}";
        List<String> cookies = List.of(COOKIE);
        IOException broken;

        Server() {
            super(null);
        }

        PairClient.Result pair() {
            SetupCode code = SetupCode.parse("https://" + host + "/#iolite-pair=" + SECRET, "iolite.example.com");
            return PairClient.exchange(code, url -> {
                opened = url;
                opens++;
                return this;
            });
        }

        boolean follows() {
            return instanceFollowRedirects;
        }

        long streamed() {
            return fixedContentLength;
        }

        @Override
        public void setRequestProperty(String name, String value) {
            asked.put(name, value);
        }

        @Override
        public OutputStream getOutputStream() {
            return sent;
        }

        @Override
        public int getResponseCode() throws IOException {
            if (broken != null) throw broken;
            return status;
        }

        @Override
        public String getContentType() {
            return type;
        }

        @Override
        public InputStream getInputStream() {
            return new ByteArrayInputStream(body.getBytes(StandardCharsets.UTF_8));
        }

        @Override
        public Map<String, List<String>> getHeaderFields() {
            Map<String, List<String>> headers = new LinkedHashMap<>();
            headers.put(null, List.of("HTTP/1.1 200 OK"));
            headers.put("set-cookie", cookies);
            return headers;
        }

        @Override
        public void connect() {}

        @Override
        public void disconnect() {}

        @Override
        public boolean usingProxy() {
            return false;
        }
    }

    @Test
    public void sendsTheCodeOnlyInTheBody() {
        Server server = new Server();
        PairClient.Result result = server.pair();
        assertNull(result.problem);
        assertEquals(List.of(COOKIE), result.cookies);
        assertEquals("https://bot.example.ts.net/auth/iolite/pair", server.opened.toString());
        assertEquals("POST", server.getRequestMethod());
        String body = new String(server.sent.toByteArray(), StandardCharsets.UTF_8);
        assertEquals("{\"code\":\"" + SECRET + "\"}", body);
        assertEquals("application/json", server.asked.get("Content-Type"));
        assertFalse(server.asked.toString().contains(SECRET));
        // The server takes a request with either of these for a web page's.
        assertFalse(server.asked.containsKey("Origin") || server.asked.containsKey("Referer"));
    }

    @Test
    public void usesTheSameRouteOnThePublicServer() {
        Server server = new Server();
        server.host = "iolite.example.com";
        assertEquals(List.of(COOKIE), server.pair().cookies);
        assertEquals("https://iolite.example.com/auth/iolite/pair", server.opened.toString());
    }

    @Test
    public void neverFollowsARedirectOrSendsTheCodeAgain() {
        Server server = new Server();
        server.status = 307;
        assertEquals(PairClient.Problem.SERVER, server.pair().problem);
        assertFalse(server.follows());
        assertEquals(1, server.opens);
        // Streaming is what keeps HttpURLConnection from repeating a request by itself.
        assertEquals(server.sent.size(), server.streamed());
    }

    @Test
    public void saysWhyACodeDidNotWork() {
        Map<Integer, PairClient.Problem> answers = Map.of(
                401, PairClient.Problem.EXPIRED,
                403, PairClient.Problem.REFUSED,
                404, PairClient.Problem.UNSUPPORTED,
                405, PairClient.Problem.UNSUPPORTED,
                429, PairClient.Problem.BUSY,
                302, PairClient.Problem.SERVER,
                502, PairClient.Problem.SERVER);
        answers.forEach((status, problem) -> {
            Server server = new Server();
            server.status = status;
            PairClient.Result result = server.pair();
            assertEquals(String.valueOf(status), problem, result.problem);
            // Even if a refusal carries some.
            assertTrue(result.cookies.isEmpty());
        });
        // Some platforms report a 401 to a streamed request this way.
        assertEquals(PairClient.Problem.EXPIRED, broken(new HttpRetryException("streaming", 401)));
        assertEquals(PairClient.Problem.UNREACHABLE, broken(new SocketTimeoutException()));
        assertEquals(PairClient.Problem.CERTIFICATE, broken(new SSLHandshakeException("untrusted")));
    }

    private static PairClient.Problem broken(IOException how) {
        Server server = new Server();
        server.broken = how;
        return server.pair().problem;
    }

    @Test
    public void refusesAnAnswerThatIsNotASignIn() {
        String[][] answers = {
            {"text/html", "{\"ok\":true}"},
            {null, "{\"ok\":true}"},
            {"application/json", "{\"ok\":false}"},
            {"application/json", "<html>"},
            {"application/json", ""},
            {"application/json", "{\"ok\":true,\"x\":\"" + "x".repeat(5000) + "\"}"},
        };
        for (String[] answer : answers) {
            Server server = new Server();
            server.type = answer[0];
            server.body = answer[1];
            assertEquals(PairClient.Problem.SERVER, server.pair().problem);
        }
        Server charset = new Server();
        charset.type = "application/json; charset=utf-8";
        charset.body = "{ \"ok\" : true }\n";
        assertNull(charset.pair().problem);
    }

    @Test
    public void keepsCookiesToThisServerAndAwayFromThePage() {
        assertNull(cookies());
        assertNull(cookies("hermes_session_at=; Max-Age=0; Secure; HttpOnly"));
        assertNull(cookies("nonsense"));
        assertNull(cookies(COOKIE + "; Domain=ts.net"));
        assertNull(cookies(COOKIE, "other=1; domain=.example.ts.net"));
        assertEquals(List.of("a=1; Path=/; Secure; HttpOnly"), cookies("a=1; Path=/"));
        assertEquals(List.of(COOKIE, "old=; Max-Age=0; Secure; HttpOnly"), cookies(COOKIE, "old=; Max-Age=0"));
    }

    /** What's kept of these headers, or null when the answer is refused. */
    private static List<String> cookies(String... headers) {
        Server server = new Server();
        server.cookies = List.of(headers);
        PairClient.Result result = server.pair();
        return result.problem == null ? result.cookies : null;
    }
}

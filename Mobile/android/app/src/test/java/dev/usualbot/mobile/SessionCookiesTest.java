package dev.usualbot.mobile;

import static org.junit.Assert.assertEquals;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Consumer;
import org.junit.Test;

public class SessionCookiesTest {
    @Test public void waitsForEveryCookieBeforeOpening() {
        List<String> sent = new ArrayList<>();
        List<Consumer<Boolean>> pending = new ArrayList<>();
        List<Boolean> finished = new ArrayList<>();
        SessionCookies.install(List.of("one", "two"), (cookie, reply) -> {
            sent.add(cookie);
            pending.add(reply);
        }, finished::add);
        assertEquals(List.of("one"), sent);
        pending.get(0).accept(true);
        assertEquals(List.of("one", "two"), sent);
        assertEquals(List.of(), finished);
        pending.get(1).accept(true);
        assertEquals(List.of(true), finished);
    }

    @Test public void refusedCookieStopsTheInstall() {
        List<String> sent = new ArrayList<>();
        List<Boolean> finished = new ArrayList<>();
        SessionCookies.install(List.of("one", "two", "three"), (cookie, reply) -> {
            sent.add(cookie);
            reply.accept(!cookie.equals("two"));
        }, finished::add);
        assertEquals(List.of("one", "two"), sent);
        assertEquals(List.of(false), finished);
    }

    @Test public void noCookiesOpensThePrivateServersLoginPage() {
        List<Boolean> finished = new ArrayList<>();
        SessionCookies.install(List.of(), (cookie, reply) -> { throw new AssertionError(); }, finished::add);
        assertEquals(List.of(true), finished);
    }
}

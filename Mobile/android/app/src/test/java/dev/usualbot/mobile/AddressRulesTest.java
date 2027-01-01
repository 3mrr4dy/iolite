package dev.usualbot.mobile;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import org.junit.Test;

public class AddressRulesTest {
    @Test
    public void followsTheSharedRules() throws Exception {
        AddressRules server = AddressRules.parse("https://bot.example.ts.net");
        int ran = 0;
        try (BufferedReader rules = new BufferedReader(new InputStreamReader(
                AddressRulesTest.class.getResourceAsStream("/rules.tsv"), StandardCharsets.UTF_8))) {
            for (String line; (line = rules.readLine()) != null; ) {
                if (line.isEmpty() || line.startsWith("#")) continue;
                String[] row = line.split("\t", -1);
                String got = row[0].equals("link")
                        ? server.destination(row[1]).name().toLowerCase(Locale.ROOT)
                        : address(row[1]);
                assertEquals(row[0] + " " + row[1], row[2], got);
                ran++;
            }
        }
        assertTrue(ran > 0);
    }

    @Test
    public void knowsTheOnePublicServerAndNoOther() throws Exception {
        AddressRules server = AddressRules.parse("https://iolite.example.com");
        assertTrue(server.isHost("iolite.example.com"));
        assertFalse(server.isHost(""));
        assertFalse(server.isHost("example.com"));
        assertFalse(AddressRules.parse("https://iolite.example.com:8443").isHost("iolite.example.com"));
        assertFalse(AddressRules.parse("https://bot.example.ts.net").isHost("iolite.example.com"));
    }

    @Test
    public void knowsTheServersOwnSignInPage() throws Exception {
        AddressRules server = AddressRules.parse("https://iolite.example.com");
        for (String path : new String[] {"/login", "/login?next=%2Fg%2Fhome", "/login#x", "/login/", "/auth/login"}) {
            assertTrue(path, server.asksToSignIn(server.origin + path));
        }
        for (String path : new String[] {"/", "/g/login", "/logins", "/?next=/login", "/settings#/login"}) {
            assertFalse(path, server.asksToSignIn(server.origin + path));
        }
        assertFalse(server.asksToSignIn("https://evil.example/login"));
        assertFalse(server.asksToSignIn(null));
    }

    @Test
    public void opensNoLinkThatHoldsASignInCode() throws Exception {
        AddressRules server = AddressRules.parse("https://iolite.example.com");
        for (String origin : new String[] {server.origin, "https://bot.example.ts.net"}) {
            assertEquals(AddressRules.Destination.BLOCKED, server.destination(origin + "/#iolite-pair=x"));
        }
        assertEquals(AddressRules.Destination.BLOCKED, server.destination(null));
    }

    private static String address(String typed) {
        try {
            AddressRules parsed = AddressRules.parse(typed);
            return (parsed.tailnet ? "tailnet " : "custom ") + parsed.origin;
        } catch (AddressRules.Refused refused) {
            return refused.problem.name().toLowerCase(Locale.ROOT);
        }
    }
}

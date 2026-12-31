package dev.usualbot.mobile;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;

import org.junit.Test;

public class SetupCodeTest {
    private static final String ORIGIN = "https://bot.example.ts.net";
    /** 43 characters, using the whole alphabet's edges. */
    private static final String SECRET = "AZaz09_-AZaz09_-AZaz09_-AZaz09_-AZaz09_-AZa";

    @Test
    public void splitsTheSignInCodeFromTheAddress() {
        SetupCode code = SetupCode.parse(ORIGIN + "/#iolite-pair=" + SECRET);
        assertEquals(ORIGIN, code.address.origin);
        assertEquals(SECRET, code.secret);
        assertFalse(code.toString().contains(SECRET));
    }

    @Test
    public void stillReadsACodeThatOnlyNamesTheServer() {
        SetupCode code = SetupCode.parse(ORIGIN);
        assertEquals(ORIGIN, code.address.origin);
        assertNull(code.secret);
    }

    @Test
    public void refusesEverythingElse() {
        String pair = "/#iolite-pair=";
        String[] refused = {
            null, "", " ", "hello", ORIGIN + "/", " " + ORIGIN, ORIGIN + "\n", ORIGIN + ":8443", ORIGIN + ":443",
            "http://bot.example.ts.net", "https://BOT.example.ts.net", "https://hermes.example.com", "https://100.101.102.103",
            "usualbot://setup?address=" + ORIGIN,
            ORIGIN + "#iolite-pair=" + SECRET,
            ORIGIN + "/?iolite-pair=" + SECRET,
            ORIGIN + "/g/home#iolite-pair=" + SECRET,
            ORIGIN + "/?next=x#iolite-pair=" + SECRET,
            ORIGIN + pair,
            ORIGIN + pair + SECRET.substring(1),
            ORIGIN + pair + SECRET + "A",
            ORIGIN + pair + SECRET + "=",
            ORIGIN + pair + SECRET + "\n",
            ORIGIN + pair + SECRET + "&to=https://evil.example",
            ORIGIN + pair + SECRET.replace('_', '+'),
            ORIGIN + pair + SECRET.replace('_', '"'),
            ORIGIN + ":8443" + pair + SECRET,
            "http://bot.example.ts.net" + pair + SECRET,
            "https://BOT.example.ts.net" + pair + SECRET,
            "https://hermes.example.com" + pair + SECRET,
            "https://bot.example.ts.net.evil.example" + pair + SECRET,
            "https://bot.example.ts.net@evil.example" + pair + SECRET,
            "https://a.b.example.ts.net" + pair + SECRET,
            "https://example.ts.net" + pair + SECRET,
        };
        for (String text : refused) assertNull(text, SetupCode.parse(text));
    }
}

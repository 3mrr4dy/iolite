package dev.usualbot.mobile;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;

import org.junit.Test;

public class SetupCodeTest {
    private static final String ORIGIN = "https://bot.example.ts.net";
    private static final String PUBLIC = "iolite.example.com";
    /** A build without a public server. */
    private static final String NONE = "";
    /** 43 characters, using the whole alphabet's edges. */
    private static final String SECRET = "AZaz09_-AZaz09_-AZaz09_-AZaz09_-AZaz09_-AZa";

    @Test
    public void genericScansNeedAnExactHttpsNameAndCode() {
        String code = "/#iolite-pair=" + SECRET;
        String origin = "https://chat.example.org";
        assertEquals(origin, SetupCode.forScan(origin + code, NONE).address.origin);
        assertNull(SetupCode.forScan(origin, NONE));
        assertNull(SetupCode.forScan(origin + code, PUBLIC));
        for (String bad : new String[]{"http://chat.example.org", "https://example.local", "https://example.internal",
                "https://127.0.0.1", "https://name@chat.example.org", origin + ":443", origin + "/path"}) {
            assertNull(SetupCode.forScan(bad + code, NONE));
        }
    }

    @Test
    public void splitsTheSignInCodeFromTheAddress() {
        for (String host : new String[] {NONE, PUBLIC}) {
            SetupCode code = SetupCode.parse(ORIGIN + "/#iolite-pair=" + SECRET, host);
            assertEquals(ORIGIN, code.address.origin);
            assertEquals(SECRET, code.secret);
            assertFalse(code.toString().contains(SECRET));
        }
    }

    @Test
    public void stillReadsACodeThatOnlyNamesTheServer() {
        SetupCode code = SetupCode.parse(ORIGIN, PUBLIC);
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
        for (String text : refused) {
            assertNull(text, SetupCode.parse(text, NONE));
            assertNull(text, SetupCode.parse(text, PUBLIC));
        }
    }

    @Test
    public void takesAPublicCodeOnlyForTheServerItWasBuiltFor() {
        String code = "/#iolite-pair=" + SECRET;
        SetupCode read = SetupCode.parse("https://" + PUBLIC + code, PUBLIC);
        assertEquals("https://" + PUBLIC, read.address.origin);
        assertEquals(SECRET, read.secret);
        assertNull(SetupCode.parse("https://" + PUBLIC + code, NONE));
        String[] refused = {
            // It has no password sign-in to fall back on.
            "https://" + PUBLIC,
            "http://" + PUBLIC + code,
            "https://" + PUBLIC + ":443" + code,
            "https://" + PUBLIC + ":8443" + code,
            "https://" + PUBLIC + "." + code,
            "https://IOLITE.example.com" + code,
            "https://other.example.com" + code,
            "https://example.com" + code,
            "https://x." + PUBLIC + code,
            "https://x" + PUBLIC + code,
            "https://" + PUBLIC + ".evil.example" + code,
            "https://" + PUBLIC + "@evil.example" + code,
            "https://evil.example/" + PUBLIC + code,
        };
        for (String text : refused) assertNull(text, SetupCode.parse(text, PUBLIC));
    }
}

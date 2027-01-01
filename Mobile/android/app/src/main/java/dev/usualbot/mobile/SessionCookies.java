package dev.usualbot.mobile;

import java.util.List;
import java.util.function.BiConsumer;
import java.util.function.Consumer;

/** Android confirms cookies asynchronously. A partially accepted pair isn't a sign-in. */
final class SessionCookies {
    private SessionCookies() {}

    static void install(List<String> cookies, BiConsumer<String, Consumer<Boolean>> write,
                        Consumer<Boolean> done) {
        if (cookies.isEmpty()) {
            done.accept(true);
            return;
        }
        write.accept(cookies.get(0), kept -> {
            if (Boolean.TRUE.equals(kept)) install(cookies.subList(1, cookies.size()), write, done);
            else done.accept(false);
        });
    }
}

package dev.usualbot.mobile;

import android.app.Activity;
import android.content.res.ColorStateList;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/** A full-screen column over the page: setup, connecting or a problem. */
final class Panel {
    private final Activity activity;
    final ScrollView view;
    private final LinearLayout whole;
    /** Where the next view goes: {@link #whole}, or a group in it. */
    private LinearLayout column;

    Panel(Activity activity) {
        this.activity = activity;
        whole = new LinearLayout(activity);
        column = whole;
        column.setOrientation(LinearLayout.VERTICAL);
        column.setGravity(Gravity.CENTER_VERTICAL);
        column.setPadding(dp(24), dp(24), dp(24), dp(24));
        ImageView mark = new ImageView(activity);
        mark.setImageResource(R.mipmap.ic_launcher);
        mark.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        LinearLayout.LayoutParams frame = new LinearLayout.LayoutParams(dp(64), dp(64));
        frame.bottomMargin = dp(20);
        column.addView(mark, frame);
        view = new ScrollView(activity);
        // Keep the form readable when the device rotates or enters split screen.
        view.addOnLayoutChangeListener((v, l, t, r, b, oldL, oldT, oldR, oldB) -> {
            int gutter = Math.max(0, (r - l - dp(480)) / 2);
            v.setPadding(gutter, 0, gutter, 0);
        });
        view.setBackgroundColor(activity.getColor(R.color.window));
        view.setFillViewport(true);
        // Touches stay off the page underneath.
        view.setClickable(true);
        view.addView(column);
    }

    /** Puts what's added next in a group of its own, which can be hidden, until {@link #endGroup}. */
    LinearLayout group() {
        LinearLayout group = new LinearLayout(activity);
        group.setOrientation(LinearLayout.VERTICAL);
        column.addView(group, wide());
        column = group;
        return group;
    }

    void endGroup() {
        column = whole;
    }

    void title(int words, int size) {
        text(activity.getString(words), size).setAccessibilityHeading(true);
    }

    TextView text(String words, int size) {
        TextView text = new TextView(activity);
        text.setText(words);
        text.setTextSize(TypedValue.COMPLEX_UNIT_SP, size);
        text.setPadding(0, 0, 0, dp(16));
        add(text);
        return text;
    }

    void add(View item) {
        column.addView(item, wide());
    }

    Button button(int label, Runnable action) {
        Button button = new Button(activity, null, android.R.attr.borderlessButtonStyle);
        button.setText(label);
        button.setTextColor(activity.getColor(R.color.accent));
        button.setAllCaps(false);
        button.setMinHeight(dp(48));
        button.setOnClickListener(tapped -> action.run());
        add(button);
        return button;
    }

    void primary(int label, Runnable action) {
        Button button = button(label, action);
        fill(activity, button);
        LinearLayout.LayoutParams layout = wide();
        layout.setMargins(0, dp(16), 0, dp(12));
        button.setLayoutParams(layout);
    }

    /** The app's filled button. */
    static void fill(Activity activity, Button button) {
        int foreground = activity.getColor(R.color.on_accent);
        button.setTextColor(foreground);
        button.setAllCaps(false);
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(activity.getColor(R.color.accent));
        shape.setCornerRadius(24 * activity.getResources().getDisplayMetrics().density);
        ColorStateList ripple = ColorStateList.valueOf((foreground & 0x00ffffff) | 0x30000000);
        button.setBackgroundTintList(null);
        button.setBackground(new RippleDrawable(ripple, shape, null));
    }

    private int dp(int size) {
        return Math.round(size * activity.getResources().getDisplayMetrics().density);
    }

    private static LinearLayout.LayoutParams wide() {
        return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
    }
}

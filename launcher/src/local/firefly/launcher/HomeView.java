package local.firefly.launcher;

import android.content.Context;
import android.graphics.Color;
import android.graphics.drawable.*;
import android.text.TextUtils;
import android.view.*;
import android.widget.*;
import java.util.*;

/** Draws the model and turns the remote's buttons into its keys. */
final class HomeView extends FrameLayout {
    private static final int BACKGROUND = 0xff101418, SURFACE = 0xff232b33, TEXT = Color.WHITE, QUIET = 0xffb4bec8, ACCENT = 0xffffc94d;
    private static final int SIDE = 56, EDGE = 24, GAP = 12, RING = 3;  // three rows and the buttons fit in 540 dp
    private final Home home;
    private final Model model;
    private final int tileWidth, tileHeight;
    private final List<View> targets = new ArrayList<>(), choices = new ArrayList<>();
    private ScrollView scroll;
    private boolean page;  // which page `scroll` was for
    private int drawn = -1;
    private boolean pressed;

    HomeView(Context context, Home home) {
        super(context);
        this.home = home;
        model = home.model;
        int width = getResources().getDisplayMetrics().widthPixels;
        tileWidth = (width - 2 * dp(SIDE) - (Model.COLUMNS - 1) * dp(GAP)) / Model.COLUMNS;
        tileHeight = tileWidth * 9 / 16;
        setBackgroundColor(BACKGROUND);
        setFocusableInTouchMode(true);
    }

    private int dp(float n) { return Math.round(n * getResources().getDisplayMetrics().density); }

    @Override protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        home.attached(this);
        render();
    }

    @Override protected void onDetachedFromWindow() {
        super.onDetachedFromWindow();
        home.detached(this);
    }

    @Override public boolean dispatchKeyEvent(KeyEvent event) { return remote(event) || super.dispatchKeyEvent(event); }

    /** True if the button is one of ours. Center acts on release, unless it was held. */
    boolean remote(KeyEvent event) {
        boolean down = event.getAction() == KeyEvent.ACTION_DOWN;
        switch (event.getKeyCode()) {
            case KeyEvent.KEYCODE_DPAD_LEFT: if (down) home.key(Model.Key.LEFT); return true;
            case KeyEvent.KEYCODE_DPAD_RIGHT: if (down) home.key(Model.Key.RIGHT); return true;
            case KeyEvent.KEYCODE_DPAD_UP: if (down) home.key(Model.Key.UP); return true;
            case KeyEvent.KEYCODE_DPAD_DOWN: if (down) home.key(Model.Key.DOWN); return true;
            case KeyEvent.KEYCODE_BACK: if (down && event.getRepeatCount() == 0) home.key(Model.Key.BACK); return true;
            case KeyEvent.KEYCODE_DPAD_CENTER: case KeyEvent.KEYCODE_ENTER: case KeyEvent.KEYCODE_NUMPAD_ENTER: case KeyEvent.KEYCODE_BUTTON_A:
                if (down && event.getRepeatCount() == 0) {
                    pressed = true;
                } else if (pressed && (!down || event.isLongPress() || event.getEventTime() - event.getDownTime() >= 500)) {
                    pressed = false;
                    home.key(down ? Model.Key.HOLD : Model.Key.OK);
                }
                return true;
            default: return false;
        }
    }

    void render() {
        if (drawn != model.version()) {
            drawn = model.version();
            build();
        }
        List<View> from = choices.isEmpty() ? targets : choices;
        int i = choices.isEmpty() ? model.focus() : model.menuFocus();
        if (i < from.size()) from.get(i).requestFocus();
    }

    private void build() {
        int y = scroll != null && page == model.all() ? scroll.getScrollY() : 0;
        page = model.all();
        removeAllViews();
        targets.clear();
        choices.clear();

        LinearLayout column = new LinearLayout(getContext());
        column.setOrientation(LinearLayout.VERTICAL);
        column.setPadding(dp(SIDE), dp(EDGE), dp(SIDE), dp(EDGE));
        column.setClipToPadding(false);
        column.addView(header(), new LinearLayout.LayoutParams(-1, dp(46)));
        List<App> tiles = model.shown();
        for (int start = 0; start < tiles.size(); start += Model.COLUMNS) {
            LinearLayout row = new LinearLayout(getContext());
            for (int i = start; i < Math.min(start + Model.COLUMNS, tiles.size()); i++) {
                LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(tileWidth, tileHeight);
                if (i > start) size.leftMargin = dp(GAP);
                row.addView(target(tile(tiles.get(i))), size);
            }
            LinearLayout.LayoutParams below = new LinearLayout.LayoutParams(-1, -2);
            below.bottomMargin = dp(GAP);
            column.addView(row, below);
        }
        if (!model.all()) {
            if (tiles.isEmpty() && !model.loading()) {
                column.addView(text("Choose All apps, then hold the center button on an app to add it here.", 20, QUIET));
            }
            LinearLayout row = new LinearLayout(getContext());
            for (String name : Model.BUTTONS) {
                TextView button = text(name, 20, TEXT);
                button.setGravity(Gravity.CENTER);
                button.setPadding(dp(24), 0, dp(24), 0);
                button.setBackground(box(SURFACE));
                LinearLayout.LayoutParams size = new LinearLayout.LayoutParams(-2, dp(48));
                size.rightMargin = dp(GAP);
                row.addView(target(button), size);
            }
            LinearLayout.LayoutParams place = new LinearLayout.LayoutParams(-1, -2);
            place.topMargin = dp(4);
            column.addView(row, place);
        }
        scroll = new ScrollView(getContext());
        scroll.setSmoothScrollingEnabled(false);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.addView(column);
        addView(scroll, new LayoutParams(-1, -1));
        scroll.post(new Runnable() {
            final ScrollView mine = scroll;
            @Override public void run() { mine.scrollTo(0, y); render(); }
        });

        if (!model.menu().isEmpty()) addView(menu(), new LayoutParams(-1, -1));
        if (model.opening() != null) {
            LinearLayout card = card("Opening " + model.opening().label + "…");
            card.addView(text("Press Back to cancel", 18, QUIET));
            addView(shade(card), new LayoutParams(-1, -1));
        }
    }

    private View header() {
        if (model.all() || model.moving()) {
            return text(model.moving() ? "Use the arrows to move it, then press the center button" : "All apps", 24, TEXT);
        }
        TextClock clock = new TextClock(getContext());
        clock.setTextSize(28);
        clock.setTextColor(TEXT);
        return clock;
    }

    private View tile(App app) {
        FrameLayout tile = new FrameLayout(getContext());
        tile.setBackground(box(SURFACE));
        tile.setClipToOutline(true);
        tile.setContentDescription(app.label);
        fill(tile, app);
        return tile;
    }

    /** The app's picture, or its name until the picture has loaded. */
    private void fill(FrameLayout tile, App app) {
        tile.removeAllViews();
        Apps.Art art = home.apps.art(app.pkg, tileWidth, tileHeight, () -> fill(tile, app));
        if (art != null) {
            ImageView picture = new ImageView(getContext());
            picture.setImageBitmap(art.bitmap);
            LayoutParams place = art.banner ? new LayoutParams(-1, -1) : new LayoutParams(-2, -2, Gravity.CENTER_HORIZONTAL | Gravity.TOP);
            if (!art.banner) place.topMargin = dp(12);
            tile.addView(picture, place);
            if (art.banner) return;
        }
        TextView name = text(app.label, 18, TEXT);
        name.setGravity(Gravity.CENTER);
        name.setMaxLines(art == null ? 2 : 1);
        name.setEllipsize(TextUtils.TruncateAt.END);
        name.setPadding(dp(12), 0, dp(12), dp(art == null ? 0 : 8));
        tile.addView(name, new LayoutParams(-1, -2, art == null ? Gravity.CENTER : Gravity.BOTTOM));
    }

    private View menu() {
        LinearLayout card = card(model.shown().get(model.focus()).label);
        for (String name : model.menu()) {
            TextView choice = text(name, 20, TEXT);
            choice.setGravity(Gravity.CENTER_VERTICAL);
            choice.setPadding(dp(20), 0, dp(20), 0);
            choice.setFocusableInTouchMode(true);
            choice.setForeground(ring(TEXT));
            card.addView(choice, new LinearLayout.LayoutParams(-1, dp(52)));
            choices.add(choice);
        }
        return shade(card);
    }

    private LinearLayout card(String title) {
        LinearLayout card = new LinearLayout(getContext());
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(24), dp(20), dp(24), dp(20));
        card.setMinimumWidth(dp(320));
        card.setBackground(box(SURFACE));
        TextView heading = text(title, 24, TEXT);
        heading.setPadding(0, 0, 0, dp(12));
        card.addView(heading);
        return card;
    }

    private View shade(View card) {
        FrameLayout shade = new FrameLayout(getContext());
        shade.setBackgroundColor(0xc0000000);
        shade.addView(card, new LayoutParams(-2, -2, Gravity.CENTER));
        return shade;
    }

    private View target(View view) {
        view.setFocusableInTouchMode(true);
        view.setForeground(ring(model.moving() ? ACCENT : TEXT));
        targets.add(view);
        return view;
    }

    private TextView text(String words, int size, int color) {
        TextView view = new TextView(getContext());
        view.setText(words);
        view.setTextSize(size);
        view.setTextColor(color);
        return view;
    }

    private Drawable box(int color) {
        GradientDrawable box = new GradientDrawable();
        box.setColor(color);
        box.setCornerRadius(dp(6));
        return box;
    }

    /** A border that shows only on the focused view. The dark line inside keeps it visible on white pictures. */
    private Drawable ring(int color) {
        LayerDrawable lines = new LayerDrawable(new Drawable[] {line(BACKGROUND, 2 * RING), line(color, RING)});
        StateListDrawable ring = new StateListDrawable();
        ring.addState(new int[] {android.R.attr.state_focused}, lines);
        return ring;
    }

    private Drawable line(int color, int width) {
        GradientDrawable line = new GradientDrawable();
        line.setStroke(dp(width), color);
        line.setCornerRadius(dp(6));
        return line;
    }
}

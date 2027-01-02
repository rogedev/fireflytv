package local.firefly.launcher;

import android.content.*;
import android.graphics.PixelFormat;
import android.os.*;
import android.provider.Settings;
import android.view.*;
import android.widget.Toast;
import java.util.*;

/**
 * Shows the grid and opens what is picked.
 *
 * For 5 seconds after Home is pressed Android will not let an app open anything. So the grid first
 * appears as an overlay, which is allowed. When the 5 seconds are up HomeActivity takes over, and
 * anything picked meanwhile opens. The overlay never stays longer than that, so it cannot end up
 * covering an app for long.
 */
final class Home {
    private static final long HOLD = 5050, GIVE_UP = HOLD + 1000;
    private static Home instance;

    final Model model = new Model();
    final Apps apps;
    private final Context context;
    private final WindowManager windows;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Set<HomeView> views = new HashSet<>();
    private final Runnable takeOver = this::takeOver, hide = this::hide, opened = this::opened;
    private HomeView overlay;
    /** Center is down. Kept here because it can be pressed on the overlay and released on the activity. */
    boolean pressed;

    static Home get(Context c) {
        if (instance == null) instance = new Home(c.getApplicationContext());
        return instance;
    }

    private Home(Context context) {
        this.context = context;
        apps = new Apps(context);
        windows = (WindowManager) context.getSystemService(Context.WINDOW_SERVICE);
    }

    void homePressed() {
        if (!model.pressedByViewer(SystemClock.uptimeMillis())) return;
        // Without the overlay the viewer is on Amazon's screen: appearing 5 seconds later would only interrupt.
        if (!Settings.canDrawOverlays(context)) return;
        main.removeCallbacksAndMessages(null);
        if (model.moving()) apps.save(model.toSave());
        pressed = false;
        model.home();
        model.hold();
        refresh();
        if (overlay == null) {
            overlay = new HomeView(new ContextThemeWrapper(context, R.style.Home), this);
            WindowManager.LayoutParams place = new WindowManager.LayoutParams(-1, -1,
                    Build.VERSION.SDK_INT >= 26 ? WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY : WindowManager.LayoutParams.TYPE_PHONE,
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED, PixelFormat.OPAQUE);
            place.setTitle("Firefly Home");
            windows.addView(overlay, place);
        }
        main.postDelayed(takeOver, HOLD);
        main.postDelayed(hide, GIVE_UP);
    }

    void refresh() {
        apps.refresh(model, this::changed);
        changed();
    }

    private void takeOver() {
        context.startActivity(new Intent(context, HomeActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_NO_ANIMATION));
        if (!model.release()) return;
        launch();
        main.postDelayed(hide, 500);  // HomeActivity may never draw, with the app already over it
    }

    /** Called when HomeActivity has drawn, or when time is up. */
    void hide() {
        if (overlay == null) return;
        main.removeCallbacks(hide);
        windows.removeViewImmediate(overlay);
        overlay = null;
    }

    void key(Model.Key key) {
        switch (model.key(key)) {
            case SAVE: apps.save(model.toSave()); break;
            case OPEN: case SETTINGS: launch(); break;  // WAIT: takeOver opens it
            case AMAZON:
                boolean underneath = model.holding();  // HomeActivity has not taken over yet
                main.removeCallbacks(takeOver);
                model.release();
                hide();
                if (!underneath) {
                    model.openingAmazon(SystemClock.uptimeMillis());
                    start(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).setPackage("com.amazon.tv.launcher"));
                }
                break;
            default:
        }
        changed();
    }

    private void launch() {
        App app = model.opening();
        boolean ok = app.pkg.isEmpty()
                ? start(new Intent(Intent.ACTION_MAIN).addCategory("android.intent.category.LEANBACK_SETTINGS"))
                        || start(new Intent("com.amazon.device.settings.action.DEVICE"))
                : start(apps.opener(app.pkg));
        if (ok) {
            main.postDelayed(opened, 1000);
        } else {
            opened();
            Toast.makeText(context, "Couldn't open " + app.label, Toast.LENGTH_LONG).show();
        }
    }

    private boolean start(Intent intent) {
        if (intent == null) return false;
        try {
            context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            return true;
        } catch (ActivityNotFoundException | SecurityException e) {
            return false;
        }
    }

    private void opened() {
        model.opened();
        changed();
    }

    void attached(HomeView view) { views.add(view); }

    void detached(HomeView view) {
        views.remove(view);
        if (views.isEmpty()) apps.keepArt(model.favorites());
    }

    void changed() { for (HomeView view : new ArrayList<>(views)) view.render(); }
}

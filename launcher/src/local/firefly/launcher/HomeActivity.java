package local.firefly.launcher;

import android.app.Activity;
import android.os.Bundle;
import android.view.*;

/** The grid as a normal screen, once Android allows it. */
public final class HomeActivity extends Activity {
    private Home home;
    private HomeView view;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        home = Home.get(this);
        view = new HomeView(this, home);
        setContentView(view);
    }

    @Override protected void onStart() {
        super.onStart();
        home.refresh();
    }

    @Override protected void onResume() {
        super.onResume();
        // Only once this has drawn, so Amazon's screen does not show through in between.
        view.getViewTreeObserver().addOnPreDrawListener(new ViewTreeObserver.OnPreDrawListener() {
            @Override public boolean onPreDraw() {
                view.getViewTreeObserver().removeOnPreDrawListener(this);
                view.postDelayed(home::hide, 50);
                return true;
            }
        });
        view.invalidate();
    }

    @Override public boolean dispatchKeyEvent(KeyEvent event) { return view.remote(event) || super.dispatchKeyEvent(event); }
}

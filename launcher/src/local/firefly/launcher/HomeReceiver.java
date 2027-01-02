package local.firefly.launcher;

import android.content.*;

/** Amazon's home screen announces each press of the Home button; this hears it. */
public final class HomeReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) { Home.get(context).homePressed(); }
}

package local.firefly.launcher;

import android.content.*;
import android.content.pm.*;
import android.graphics.*;
import android.graphics.drawable.Drawable;
import android.os.Handler;
import android.os.Looper;
import java.util.*;
import java.util.concurrent.*;

/** The apps on this TV, their pictures, and the saved favorites. Use from the main thread. */
final class Apps {
    static final class Art {
        final Bitmap bitmap;
        final boolean banner;  // has the app's name in it
        Art(Bitmap bitmap, boolean banner) { this.bitmap = bitmap; this.banner = banner; }
    }

    private static final String APPSTORE = "com.amazon.venezia";
    private final Context context;
    private final SharedPreferences saved;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Map<String, Art> art = new HashMap<>();
    private final Map<String, List<Runnable>> waiting = new HashMap<>();

    Apps(Context context) {
        this.context = context;
        saved = context.getSharedPreferences("home", Context.MODE_PRIVATE);
    }

    /** Fills the model at once from the last known list, then again once the TV has been asked. */
    void refresh(Model model, Runnable changed) {
        List<App> known = new ArrayList<>();
        for (String line : saved.getString("apps", "").split("\n")) {
            String[] part = line.split("\t");
            if (part.length == 3) known.add(new App(part[0], part[1], part[2].equals("system")));
        }
        if (!known.isEmpty()) model.load(known, favorites(known));
        worker.execute(() -> {
            List<App> now = read();
            main.post(() -> {
                StringBuilder lines = new StringBuilder();
                for (App app : now) lines.append(app.pkg).append('\t').append(app.label).append('\t').append(app.system ? "system" : "own").append('\n');
                saved.edit().putString("apps", lines.toString()).apply();
                model.load(now, favorites(now));
                changed.run();
            });
        });
    }

    private List<String> favorites(List<App> apps) {
        String lines = saved.getString("favorites", null);
        if (lines != null) return Arrays.asList(lines.split("\n"));
        if (apps.isEmpty()) return new ArrayList<>();  // not read properly yet: choose next time
        List<String> first = Favorites.firstRun(apps);
        save(first);
        return first;
    }

    void save(List<String> favorites) { saved.edit().putString("favorites", String.join("\n", favorites)).apply(); }

    /** TV apps, apps the owner installed, and the Appstore. Not the system's own tools. */
    private List<App> read() {
        PackageManager pm = context.getPackageManager();
        Map<String, App> found = new HashMap<>();
        for (String category : new String[] {Intent.CATEGORY_LEANBACK_LAUNCHER, Intent.CATEGORY_LAUNCHER}) {
            for (ResolveInfo info : pm.queryIntentActivities(new Intent(Intent.ACTION_MAIN).addCategory(category), 0)) {
                ApplicationInfo app = info.activityInfo.applicationInfo;
                boolean system = (app.flags & ApplicationInfo.FLAG_SYSTEM) != 0;
                if (app.packageName.equals(context.getPackageName()) || found.containsKey(app.packageName)) continue;
                if (category.equals(Intent.CATEGORY_LAUNCHER) && system && !app.packageName.equals(APPSTORE)) continue;
                String label = app.loadLabel(pm).toString().replaceAll("\\s+", " ").trim();
                found.put(app.packageName, new App(app.packageName, label.isEmpty() ? app.packageName : label, system));
            }
        }
        List<App> list = new ArrayList<>(found.values());
        list.sort((a, b) -> a.label.compareToIgnoreCase(b.label));
        return list;
    }

    /** The app's picture, or null while it loads; `ready` then runs. */
    Art art(String pkg, int width, int height, Runnable ready) {
        Art have = art.get(pkg);
        if (have != null) return have;
        List<Runnable> others = waiting.get(pkg);
        if (others != null) {
            others.add(ready);
            return null;
        }
        waiting.put(pkg, new ArrayList<>(Collections.singletonList(ready)));
        worker.execute(() -> {
            Art loaded = draw(pkg, width, height);
            main.post(() -> {
                List<Runnable> all = waiting.remove(pkg);
                if (loaded == null) return;
                art.put(pkg, loaded);
                for (Runnable one : all) one.run();
            });
        });
        return null;
    }

    private Art draw(String pkg, int width, int height) {
        try {
            PackageManager pm = context.getPackageManager();
            Drawable picture = null;
            Intent tv = pm.getLeanbackLaunchIntentForPackage(pkg);
            if (tv != null) picture = pm.getActivityBanner(tv);
            if (picture == null) picture = pm.getApplicationBanner(pkg);
            boolean banner = picture != null;
            if (!banner) {
                picture = pm.getApplicationIcon(pkg);
                width = height = height / 2;
            }
            // Drawn at the size shown: some apps ship pictures many times larger.
            Bitmap bitmap = Bitmap.createBitmap(width, height, banner ? Bitmap.Config.RGB_565 : Bitmap.Config.ARGB_8888);
            picture.setBounds(0, 0, width, height);
            picture.draw(new Canvas(bitmap));
            return new Art(bitmap, banner);
        } catch (PackageManager.NameNotFoundException | RuntimeException | OutOfMemoryError e) {
            return null;  // the tile keeps showing the name
        }
    }

    /** Keeps only these pictures in memory. */
    void keepArt(Collection<String> packages) { art.keySet().retainAll(packages); }

    /** Null if the app cannot be opened. */
    Intent opener(String pkg) {
        PackageManager pm = context.getPackageManager();
        Intent intent = pm.getLeanbackLaunchIntentForPackage(pkg);
        if (intent == null) intent = pm.getLaunchIntentForPackage(pkg);
        return intent == null ? null : intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
    }
}

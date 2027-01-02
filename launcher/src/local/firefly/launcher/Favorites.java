package local.firefly.launcher;

import java.util.*;

/** Which apps are up front, and in what order. */
public final class Favorites {
    private static final int FIRST_RUN_LIMIT = 12;
    private static final List<String> POPULAR = Arrays.asList(
            "com.netflix.ninja", "com.amazon.firebat", "com.disney.disneyplus", "com.amazon.firetv.youtube",
            "com.hbo.hbonow", "com.spotify.tv.android", "com.crunchyroll.crunchyroid");

    private Favorites() {}

    /** The saved favorites that are still installed, once each. */
    public static List<String> visible(List<String> saved, List<App> apps) {
        Set<String> kept = new LinkedHashSet<>(saved);
        kept.retainAll(packages(apps));
        return new ArrayList<>(kept);
    }

    /** What to show before anyone has chosen: popular apps, then the others the owner installed. */
    public static List<String> firstRun(List<App> apps) {
        Set<String> picks = new LinkedHashSet<>(POPULAR);
        picks.retainAll(packages(apps));
        List<App> others = new ArrayList<>(apps);
        others.sort((a, b) -> a.label.compareToIgnoreCase(b.label));
        for (App app : others) if (!app.system) picks.add(app.pkg);
        List<String> list = new ArrayList<>(picks);
        return new ArrayList<>(list.subList(0, Math.min(FIRST_RUN_LIMIT, list.size())));
    }

    /** Unchanged if either place is off the end. */
    public static List<String> move(List<String> list, int from, int to) {
        List<String> moved = new ArrayList<>(list);
        if (from >= 0 && to >= 0 && from < list.size() && to < list.size()) moved.add(to, moved.remove(from));
        return moved;
    }

    private static Set<String> packages(List<App> apps) {
        Set<String> names = new HashSet<>();
        for (App app : apps) names.add(app.pkg);
        return names;
    }
}

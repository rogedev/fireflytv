package local.firefly.launcher;

import java.util.*;

/**
 * What is on screen and what each remote key does. The overlay and the activity both draw this one
 * model, so nothing is lost when one takes over from the other.
 */
public final class Model {
    public enum Key { LEFT, RIGHT, UP, DOWN, OK, HOLD, BACK }
    public enum Action { NONE, SAVE, WAIT, OPEN, SETTINGS, AMAZON, CANCEL }

    public static final int COLUMNS = 4;
    /** The row under the favorites. */
    public static final List<String> BUTTONS = Collections.unmodifiableList(Arrays.asList("All apps", "Settings", "Amazon home"));

    private List<App> apps = new ArrayList<>();
    private List<String> favorites = new ArrayList<>();
    private List<String> saved = new ArrayList<>();  // also holds favorites that are not installed right now
    private boolean all, moving, holding;
    private int focus, menuFocus, version;
    private List<String> menu = new ArrayList<>();
    private App opening;
    private long ignoreUntil = Long.MIN_VALUE;

    public boolean all() { return all; }
    /** The first reading of the TV's apps has not finished. */
    public boolean loading() { return apps.isEmpty(); }
    public boolean moving() { return moving; }
    public List<String> menu() { return menu; }
    public int menuFocus() { return menuFocus; }
    public App opening() { return opening; }
    public List<String> favorites() { return new ArrayList<>(favorites); }
    /** Counts the tiles first, then the buttons. */
    public int focus() { return focus; }
    /** Goes up when anything besides the focus changes. */
    public int version() { return version; }

    /** The tiles on this page. */
    public List<App> shown() {
        if (all) return new ArrayList<>(apps);
        List<App> list = new ArrayList<>();
        for (String pkg : favorites) for (App app : apps) if (app.pkg.equals(pkg)) list.add(app);
        return list;
    }

    /** The favorites in order, with the ones that are turned off or updating still in their places. */
    public List<String> toSave() {
        List<String> list = new ArrayList<>(favorites);
        for (int i = 0; i < saved.size(); i++) {
            if (Favorites.visible(saved.subList(i, i + 1), apps).isEmpty()) list.add(Math.min(i, list.size()), saved.get(i));
        }
        return list;
    }

    public void load(List<App> newApps, List<String> newSaved) {
        if (!moving) saved = new ArrayList<>(newSaved);
        List<String> kept = Favorites.visible(moving ? favorites : saved, newApps);
        if (newApps.equals(apps) && kept.equals(favorites)) return;
        boolean first = apps.isEmpty();
        List<App> before = shown();
        apps = new ArrayList<>(newApps);
        favorites = kept;
        List<App> now = shown();
        if (first) {
            focus = 0;
        } else if (focus >= before.size()) {
            focus = now.size() + focus - before.size();
        } else {
            int same = -1;
            for (int i = 0; i < now.size(); i++) if (now.get(i).pkg.equals(before.get(focus).pkg)) same = i;
            focus = same >= 0 ? same : Math.max(0, Math.min(focus, now.size() - 1));
            if (same < 0) moving = false;
        }
        closeMenu();
        if (opening != null && !opening.pkg.isEmpty() && Favorites.visible(Collections.singletonList(opening.pkg), apps).isEmpty()) opening = null;
        version++;
    }

    /** Back to the top of the favorites, as after pressing Home. */
    public void home() {
        all = moving = false;
        focus = 0;
        opening = null;
        closeMenu();
        version++;
    }

    /** Opening Amazon's home screen makes it announce a Home press, which must not bring the grid back. */
    public void openingAmazon(long now) { ignoreUntil = now + 3000; }

    /** Whether an announced Home press came from the viewer, not from openingAmazon. */
    public boolean pressedByViewer(long now) {
        boolean ours = now <= ignoreUntil;
        ignoreUntil = Long.MIN_VALUE;
        return !ours;
    }

    /** Nothing can be opened until release(): what is picked waits. */
    public void hold() { holding = true; }
    public boolean holding() { return holding; }

    /** Returns whether something was picked and is waiting to open. */
    public boolean release() {
        holding = false;
        return opening != null;
    }

    public void opened() {
        opening = null;
        version++;
    }

    public Action key(Key key) {
        if (opening != null) {
            if (key != Key.BACK) return Action.NONE;
            opened();
            return Action.CANCEL;
        }
        if (!menu.isEmpty()) return menuKey(key);
        if (moving) return movingKey(key);
        switch (key) {
            case OK: return choose();
            case HOLD: openMenu(); return Action.NONE;
            case BACK:
                if (all) {
                    all = false;
                    focus = favorites.size();
                    version++;
                }
                return Action.NONE;
            default: focus = step(key); return Action.NONE;
        }
    }

    private Action choose() {
        List<App> tiles = shown();
        if (focus < tiles.size()) return open(tiles.get(focus), Action.OPEN);
        if (all) return Action.NONE;
        switch (focus - tiles.size()) {
            case 0:
                all = true;
                focus = 0;
                version++;
                return Action.NONE;
            case 1: return open(new App("", BUTTONS.get(1), true), Action.SETTINGS);
            default: return Action.AMAZON;
        }
    }

    private Action open(App app, Action action) {
        opening = app;
        version++;
        return holding ? Action.WAIT : action;
    }

    private void openMenu() {
        List<App> tiles = shown();
        if (focus >= tiles.size()) return;
        menu = !all ? Arrays.asList("Move", "Hide") : Collections.singletonList(
                favorites.contains(tiles.get(focus).pkg) ? "Remove from favorites" : "Add to favorites");
        menuFocus = 0;
        version++;
    }

    private void closeMenu() {
        menu = new ArrayList<>();
        menuFocus = 0;
    }

    private Action menuKey(Key key) {
        if (key == Key.UP || key == Key.DOWN) {
            menuFocus = Math.max(0, Math.min(menu.size() - 1, menuFocus + (key == Key.UP ? -1 : 1)));
            return Action.NONE;
        }
        if (key != Key.OK && key != Key.BACK) return Action.NONE;
        boolean move = !all && menuFocus == 0;
        closeMenu();
        version++;
        if (key == Key.BACK) return Action.NONE;
        if (move) {
            moving = true;
            return Action.NONE;
        }
        String pkg = shown().get(focus).pkg;
        if (!favorites.remove(pkg)) favorites.add(pkg);
        if (!all) focus = Math.max(0, Math.min(focus, favorites.size() - 1));
        return Action.SAVE;
    }

    private Action movingKey(Key key) {
        if (key == Key.OK || key == Key.BACK) {
            moving = false;
            version++;
            return Action.SAVE;
        }
        int to = step(key);
        if (key == Key.HOLD || to == focus || to >= favorites.size()) return Action.NONE;
        favorites = Favorites.move(favorites, focus, to);
        focus = to;
        version++;
        return Action.NONE;
    }

    /** Where an arrow leads. Stays put at the edges. */
    private int step(Key key) {
        int tiles = shown().size(), end = all ? tiles : tiles + BUTTONS.size();
        boolean onButtons = focus >= tiles;
        int column = onButtons ? focus - tiles : focus % COLUMNS;
        int rowStart = focus - column, rowEnd = onButtons ? end : Math.min(tiles, rowStart + COLUMNS);
        switch (key) {
            case LEFT: return column > 0 ? focus - 1 : focus;
            case RIGHT: return focus + 1 < rowEnd ? focus + 1 : focus;
            case UP:
                if (!onButtons) return focus >= COLUMNS ? focus - COLUMNS : focus;
                if (tiles == 0) return focus;
                return Math.min(tiles - 1, (tiles - 1) / COLUMNS * COLUMNS + column);
            case DOWN:
                if (onButtons) return focus;
                if (rowEnd < tiles) return Math.min(tiles - 1, focus + COLUMNS);
                return all ? focus : tiles + Math.min(column, BUTTONS.size() - 1);
            default: return focus;
        }
    }
}

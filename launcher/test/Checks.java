import local.firefly.launcher.*;
import local.firefly.launcher.Model.*;
import java.util.*;

/** Tests the parts that do not need a TV. Run by build.sh. */
public class Checks {
    static void check(boolean ok) { if (!ok) throw new AssertionError(); }
    static void same(Object got, Object want) { if (!got.equals(want)) throw new AssertionError("got " + got + ", want " + want); }

    static List<App> apps(String... names) {
        List<App> list = new ArrayList<>();
        for (String n : names) list.add(new App(n, n.toUpperCase(), false));
        return list;
    }
    static Model model(int favorites) {
        Model m = new Model();
        List<App> all = apps("a", "b", "c", "d", "e", "f", "g", "h", "i");
        List<String> saved = new ArrayList<>();
        for (int i = 0; i < favorites; i++) saved.add(all.get(i).pkg);
        m.load(all, saved);
        return m;
    }
    static Action press(Model m, Key... keys) { Action a = Action.NONE; for (Key k : keys) a = m.key(k); return a; }

    public static void main(String[] args) {
        favorites(); moving(); holding(); allApps(); opening(); changes(); amazonHome(); handover(); missing();
        System.out.println("all checks passed");
    }

    static void favorites() {
        same(Favorites.visible(List.of("b", "gone", "a", "b"), apps("a", "b", "c")), List.of("b", "a"));
        same(Favorites.move(List.of("a", "b", "c"), 0, 2), List.of("b", "c", "a"));
        same(Favorites.move(List.of("a", "b"), 1, 5), List.of("a", "b"));
        List<App> tv = List.of(new App("z.app", "Zed", false), new App("com.amazon.venezia", "Appstore", true),
                new App("com.netflix.ninja", "Netflix", true), new App("m.app", "abc", false));
        same(Favorites.firstRun(tv), List.of("com.netflix.ninja", "m.app", "z.app"));
        List<App> many = new ArrayList<>();
        for (int i = 0; i < 30; i++) many.add(new App("p" + i, "P" + i, false));
        same(Favorites.firstRun(many).size(), 12);
    }

    static void moving() {
        // Two rows of favorites (4 + 2), then All apps, Settings, Amazon home.
        Model m = model(6);
        same(m.focus(), 0);
        press(m, Key.LEFT); same(m.focus(), 0);
        press(m, Key.RIGHT, Key.RIGHT, Key.RIGHT); same(m.focus(), 3);
        press(m, Key.RIGHT); same(m.focus(), 3);             // rows do not wrap
        press(m, Key.DOWN); same(m.focus(), 5);              // shorter row: its last app
        press(m, Key.DOWN); same(m.focus(), 7);              // Settings
        same(press(m, Key.OK), Action.SETTINGS); same(m.opening().label, "Settings");
        press(m, Key.BACK, Key.RIGHT); same(press(m, Key.OK), Action.AMAZON);
        press(m, Key.RIGHT, Key.DOWN); same(m.focus(), 8);
        press(m, Key.UP); same(m.focus(), 5);
        press(m, Key.UP); same(m.focus(), 1);
        press(m, Key.UP); same(m.focus(), 1);
        same(press(m, Key.BACK), Action.NONE); same(m.focus(), 1);

        Model none = model(0);                               // no favorites: the bottom row still works
        same(none.focus(), 0); press(none, Key.UP, Key.RIGHT);
        same(press(none, Key.OK), Action.SETTINGS);
    }

    static void holding() {
        Model m = model(6);
        press(m, Key.HOLD);
        same(m.menu(), List.of("Move", "Hide"));
        press(m, Key.BACK); check(m.menu().isEmpty());
        press(m, Key.HOLD, Key.OK);                          // Move
        check(m.moving());
        press(m, Key.RIGHT); same(m.favorites(), List.of("b", "a", "c", "d", "e", "f")); same(m.focus(), 1);
        press(m, Key.DOWN); same(m.favorites(), List.of("b", "c", "d", "e", "f", "a")); same(m.focus(), 5);
        press(m, Key.DOWN); same(m.focus(), 5);              // cannot leave the grid while moving
        same(press(m, Key.OK), Action.SAVE); check(!m.moving());
        press(m, Key.HOLD, Key.DOWN); same(press(m, Key.OK), Action.SAVE);   // Hide
        same(m.favorites(), List.of("b", "c", "d", "e", "f")); same(m.focus(), 4);
        press(m, Key.HOLD, Key.OK, Key.LEFT); same(press(m, Key.BACK), Action.SAVE); check(!m.moving());
        press(m, Key.DOWN, Key.HOLD); check(m.menu().isEmpty());             // nothing to hold on the bottom row
        Model one = model(1);
        press(one, Key.HOLD, Key.DOWN, Key.OK); same(one.favorites(), List.of()); same(one.focus(), 0);
    }

    static void allApps() {
        Model m = model(2);
        press(m, Key.DOWN, Key.OK); check(m.all()); same(m.focus(), 0); same(m.shown().size(), 9);
        press(m, Key.DOWN, Key.DOWN, Key.DOWN); same(m.focus(), 8);
        press(m, Key.HOLD); same(m.menu(), List.of("Add to favorites"));
        same(press(m, Key.OK), Action.SAVE); same(m.favorites(), List.of("a", "b", "i")); same(m.focus(), 8);
        press(m, Key.HOLD); same(m.menu(), List.of("Remove from favorites"));
        press(m, Key.OK); same(m.favorites(), List.of("a", "b"));
        press(m, Key.BACK); check(!m.all()); same(m.focus(), 2);             // back on the All apps button
        press(m, Key.OK); m.home(); check(!m.all()); same(m.focus(), 0);     // Home always starts at the top
    }

    static void opening() {
        Model m = model(3);
        press(m, Key.RIGHT); same(press(m, Key.OK), Action.OPEN); same(m.opening().label, "B");
        same(press(m, Key.RIGHT), Action.NONE); same(m.focus(), 1);          // nothing else moves meanwhile
        same(press(m, Key.OK), Action.NONE);
        same(press(m, Key.BACK), Action.CANCEL); check(m.opening() == null);
        press(m, Key.OK); m.opened(); check(m.opening() == null);
        press(m, Key.OK); m.home(); check(m.opening() == null);
    }

    static void changes() {
        // An app is removed while it is focused, held or being moved.
        Model m = model(3);
        press(m, Key.RIGHT, Key.RIGHT, Key.HOLD);
        m.load(apps("a", "b"), m.favorites());
        same(m.shown().size(), 2); check(m.menu().isEmpty()); same(m.focus(), 1);
        press(m, Key.HOLD, Key.OK); m.load(apps("a"), m.favorites());
        check(!m.moving()); same(m.focus(), 0);
        // One that comes back, such as after an update, is still a favorite in its place.
        m.load(apps("a", "b"), List.of("b", "a")); same(m.shown().get(0).pkg, "b");
        // Loading the same apps again disturbs nothing.
        Model n = model(6); press(n, Key.RIGHT, Key.HOLD, Key.DOWN);
        int before = n.version(); n.load(apps("a", "b", "c", "d", "e", "f", "g", "h", "i"), n.favorites());
        same(n.version(), before); same(n.menuFocus(), 1); same(n.focus(), 1);
        // While moving, a reload keeps the order on screen, not the saved one.
        Model r = model(3); press(r, Key.HOLD, Key.OK, Key.RIGHT);
        r.load(apps("a", "b", "c", "d", "e", "f", "g", "h", "i"), List.of("a", "b", "c"));
        same(r.favorites(), List.of("b", "a", "c")); check(r.moving());
    }

    static void amazonHome() {
        // Opening Amazon's home makes it announce a Home press. That one is not the viewer's.
        Model m = model(2);
        check(m.pressedByViewer(1000));
        m.openingAmazon(2000);
        check(!m.pressedByViewer(2050));
        check(m.pressedByViewer(2100));                      // only one is ignored
        m.openingAmazon(5000);
        check(m.pressedByViewer(8001));                      // it never came: a later press is real
    }

    static void handover() {
        // For 5 seconds after Home nothing can open, so a pick waits; afterwards it opens at once.
        Model m = model(3);
        m.hold();
        same(press(m, Key.OK), Action.WAIT); same(m.opening().label, "A");
        check(m.release());                                  // time is up, and something was picked
        m.opened();
        same(press(m, Key.OK), Action.OPEN);                 // even if the overlay is still fading out
        m.opened(); m.hold(); check(!m.release());
        m.hold(); press(m, Key.DOWN, Key.RIGHT); same(press(m, Key.OK), Action.WAIT); same(m.opening().label, "Settings");
    }

    static void missing() {
        // A favorite that is turned off or updating keeps its place, even if the others are rearranged.
        Model m = new Model();
        m.load(apps("a", "c", "d"), List.of("a", "b", "c"));
        same(m.favorites(), List.of("a", "c"));
        press(m, Key.HOLD, Key.OK, Key.RIGHT, Key.OK);
        same(m.toSave(), List.of("c", "b", "a"));
        m.load(apps("a", "b", "c", "d"), m.toSave());
        same(m.favorites(), List.of("c", "b", "a"));
        press(m, Key.RIGHT, Key.LEFT, Key.LEFT, Key.HOLD, Key.DOWN, Key.OK);   // Hide really removes
        same(m.toSave(), List.of("b", "a"));
    }
}

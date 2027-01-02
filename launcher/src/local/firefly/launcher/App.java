package local.firefly.launcher;

/** One app that can be opened. */
public final class App {
    public final String pkg, label;
    public final boolean system;

    public App(String pkg, String label, boolean system) {
        this.pkg = pkg;
        this.label = label;
        this.system = system;
    }

    @Override public boolean equals(Object o) {
        return o instanceof App && ((App) o).pkg.equals(pkg) && ((App) o).label.equals(label) && ((App) o).system == system;
    }
    @Override public int hashCode() { return pkg.hashCode(); }
    @Override public String toString() { return pkg; }
}

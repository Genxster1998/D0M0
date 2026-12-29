package domo;

import android.app.Application;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.res.Configuration;
import android.content.res.Resources;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.AdaptiveIconDrawable;
import android.graphics.drawable.Drawable;
import android.os.Build;
import android.os.Looper;
import android.util.DisplayMetrics;

import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.IOException;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.List;

/**
 * Tells Domo the names and icons of the phone's apps.
 *
 * Android runs it from its temporary folder for adb's own user. So it needs
 * neither root nor an app on the phone, and nothing is installed:
 *
 *     CLASSPATH=/data/local/tmp/domo-app-icons.jar app_process / domo.AppIcons [package…]
 *
 * It writes three things for each app that can be opened from the home screen,
 * or only for those that are asked for: the component, the name, and a PNG.
 * Each comes after its length, in four bytes, the highest first. The length is
 * 0 for what the phone couldn't tell.
 */
public final class AppIcons {
    /** What an icon measures on the sharpest screens. */
    private static final int SIZE = 192;

    /** Whether the phone is light or dark right now: some icons are too. 0 if unknown. */
    private static int night;

    private AppIcons() {}

    public static void main(String[] packages) {
        DataOutputStream answer = new DataOutputStream(new BufferedOutputStream(new FileOutputStream(FileDescriptor.out), 1 << 16));
        // Some phones' own code prints things, which mustn't get in between.
        System.setOut(System.err);
        int status = 0;
        try {
            PackageManager apps = systemContext().getPackageManager();
            night = night();
            for (ResolveInfo entry : entries(apps, packages)) {
                ActivityInfo app = entry.activityInfo;
                write(answer, (app.packageName + "/" + app.name).getBytes("UTF-8"));
                write(answer, name(app, apps).getBytes("UTF-8"));
                write(answer, icon(app, apps));
                answer.flush();
            }
        } catch (Throwable problem) {
            problem.printStackTrace();
            status = 1;
        }
        // Threads of Android's would keep it running.
        System.exit(status);
    }

    private static void write(DataOutputStream answer, byte[] data) throws IOException {
        answer.writeInt(data.length);
        answer.write(data);
    }

    /** What the home screen would list. */
    private static List<ResolveInfo> entries(PackageManager apps, String[] packages) {
        Intent home = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);
        if (packages.length == 0) return apps.queryIntentActivities(home, 0);
        List<ResolveInfo> entries = new ArrayList<>();
        for (String name : packages) entries.addAll(apps.queryIntentActivities(new Intent(home).setPackage(name), 0));
        return entries;
    }

    private static String name(ActivityInfo app, PackageManager apps) {
        try {
            return app.loadLabel(apps).toString();
        } catch (Throwable problem) {
            return "";
        }
    }

    // Icons

    /** One that can't be drawn is no reason to do without the others. */
    private static byte[] icon(ActivityInfo app, PackageManager apps) {
        try {
            Drawable icon = load(app, apps);
            Bitmap picture = Build.VERSION.SDK_INT >= 26 ? square(icon) : null;
            if (picture == null) {
                picture = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888);
                icon.setBounds(0, 0, SIZE, SIZE);
                icon.draw(new Canvas(picture));
            }
            ByteArrayOutputStream file = new ByteArrayOutputStream();
            picture.compress(Bitmap.CompressFormat.PNG, 100, file);
            picture.recycle();
            return file.toByteArray();
        } catch (Throwable problem) {
            System.err.println(app.packageName + ": " + problem);
            return new byte[0];
        }
    }

    /** As sharp as the app has it, or the one that Android shows without any. */
    private static Drawable load(ActivityInfo app, PackageManager apps) {
        try {
            Resources resources = apps.getResourcesForApplication(app.applicationInfo);
            if (night != 0) {
                Configuration look = new Configuration(resources.getConfiguration());
                look.uiMode = look.uiMode & ~Configuration.UI_MODE_NIGHT_MASK | night;
                resources.updateConfiguration(look, resources.getDisplayMetrics());
            }
            Drawable icon = resources.getDrawableForDensity(app.getIconResource(), DisplayMetrics.DENSITY_XXXHIGH, null);
            if (icon != null) return icon;
        } catch (Exception problem) {
            // Android tries as well.
        }
        return app.loadUnbadgedIcon(apps);
    }

    /**
     * Since Android 8, an icon has two layers without a shape, which every phone
     * cuts out as it likes. Here it stays a full square, for the Mac to cut.
     * Null for an icon that has a shape of its own.
     */
    private static Bitmap square(Drawable icon) {
        if (!(icon instanceof AdaptiveIconDrawable)) return null;
        AdaptiveIconDrawable layers = (AdaptiveIconDrawable) icon;
        Bitmap picture = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(picture);
        // They reach further than what is ever seen of them, by a quarter on each side.
        int more = SIZE / 4;
        for (Drawable layer : new Drawable[] {layers.getBackground(), layers.getForeground()}) {
            if (layer == null) continue;
            layer.setBounds(-more, -more, SIZE + more, SIZE + more);
            layer.draw(canvas);
        }
        int[] pixels = new int[SIZE * SIZE];
        picture.getPixels(pixels, 0, SIZE, 0, 0, SIZE, SIZE);
        for (int pixel : pixels) {
            // Something shines through, so it isn't a square.
            if (pixel >>> 24 != 255) return null;
        }
        picture.setHasAlpha(false);
        return picture;
    }

    // Android without an app

    /**
     * What an app gets from Android when it starts. Here nobody hands it out,
     * so this makes one the way Android's own programs do.
     */
    static Context systemContext() throws Exception {
        Looper.prepareMainLooper();
        Class<?> type = Class.forName("android.app.ActivityThread");
        Constructor<?> maker = type.getDeclaredConstructor();
        maker.setAccessible(true);
        Object thread = maker.newInstance();
        set(type, "sCurrentActivityThread", thread, thread);
        set(type, "mSystemThread", thread, true);
        if (Build.VERSION.SDK_INT >= 31) {
            try {
                // Samsung's Android looks for the settings in there.
                Constructor<?> settings = Class.forName("android.app.ConfigurationController")
                        .getDeclaredConstructor(Class.forName("android.app.ActivityThreadInternal"));
                settings.setAccessible(true);
                set(type, "mConfigurationController", thread, settings.newInstance(thread));
            } catch (ReflectiveOperationException problem) {
                // Others get by without.
            }
        }
        Context context = (Context) type.getDeclaredMethod("getSystemContext").invoke(thread);
        try {
            // Icons with layers ask the running app for the shape that icons have.
            set(type, "mInitialApplication", thread, Instrumentation.newApplication(Application.class, context));
        } catch (ReflectiveOperationException | RuntimeException problem) {
            // Those that don't ask are left.
        }
        return context;
    }

    /** Apps are told, and everybody else has to ask. */
    private static int night() {
        try {
            Object manager = Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null);
            Configuration now = (Configuration) Class.forName("android.app.IActivityManager").getMethod("getConfiguration").invoke(manager);
            return now.uiMode & Configuration.UI_MODE_NIGHT_MASK;
        } catch (ReflectiveOperationException | RuntimeException problem) {
            // Before Android 8, and nothing was dark then.
            return 0;
        }
    }

    private static void set(Class<?> type, String name, Object object, Object value) throws ReflectiveOperationException {
        Field field = type.getDeclaredField(name);
        field.setAccessible(true);
        field.set(object, value);
    }
}

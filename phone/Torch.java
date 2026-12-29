package domo;

import android.content.AttributionSource;
import android.content.Context;
import android.content.ContextWrapper;
import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraManager;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.os.SystemClock;

import java.io.IOException;
import java.lang.reflect.Constructor;

/**
 * Turns on the phone's flashlight, and says "on" when it is:
 *
 *     CLASSPATH=/data/local/tmp/domo-app-icons.jar app_process / domo.Torch
 *
 * Android only leaves it on for as long as whoever asked for it is around. So
 * this stays until its input ends, until nothing has come in for a while, as
 * the Mac may just be gone, or until somebody turns the light off on the phone.
 */
public final class Torch {
    /** Milliseconds without a word from the Mac. */
    private static final long PATIENCE = 35_000;

    private static volatile long heard = SystemClock.elapsedRealtime();
    private static boolean wasOn;

    private Torch() {}

    public static void main(String[] arguments) {
        try {
            final CameraManager cameras = cameras(new Shell(AppIcons.systemContext()));
            final String camera = withFlash(cameras);
            if (camera == null) {
                System.err.println("This phone has no flashlight.");
                System.exit(3);
            }
            final Handler handler = new Handler(Looper.getMainLooper());
            cameras.registerTorchCallback(new CameraManager.TorchCallback() {
                @Override
                public void onTorchModeChanged(String id, boolean isOn) {
                    if (!id.equals(camera)) return;
                    if (isOn && !wasOn) {
                        wasOn = true;
                        System.out.println("on");
                        System.out.flush();
                    } else if (!isOn && wasOn) {
                        System.exit(0);
                    }
                }

                @Override
                public void onTorchModeUnavailable(String id) {
                    if (!id.equals(camera)) return;
                    System.err.println("The camera is in use.");
                    System.exit(4);
                }
            }, handler);
            cameras.setTorchMode(camera, true);

            Thread listener = new Thread(() -> {
                byte[] some = new byte[64];
                try {
                    while (System.in.read(some) >= 0) heard = SystemClock.elapsedRealtime();
                } catch (IOException problem) {
                    // The same as the end of it.
                }
                off(cameras, camera);
            });
            listener.start();
            handler.postDelayed(new Runnable() {
                @Override
                public void run() {
                    if (SystemClock.elapsedRealtime() - heard > PATIENCE) off(cameras, camera);
                    handler.postDelayed(this, 5_000);
                }
            }, 5_000);
            Looper.loop();
        } catch (Throwable problem) {
            problem.printStackTrace();
            System.exit(1);
        }
    }

    private static void off(CameraManager cameras, String camera) {
        try {
            cameras.setTorchMode(camera, false);
        } catch (Exception problem) {
            // It goes off with this program anyway.
        }
        System.exit(0);
    }

    /** The first one at the back that has one, or else any. */
    private static String withFlash(CameraManager cameras) throws Exception {
        String any = null;
        for (String id : cameras.getCameraIdList()) {
            CameraCharacteristics about = cameras.getCameraCharacteristics(id);
            if (!Boolean.TRUE.equals(about.get(CameraCharacteristics.FLASH_INFO_AVAILABLE))) continue;
            Integer facing = about.get(CameraCharacteristics.LENS_FACING);
            if (facing != null && facing == CameraCharacteristics.LENS_FACING_BACK) return id;
            if (any == null) any = id;
        }
        return any;
    }

    private static CameraManager cameras(Context context) throws Exception {
        Constructor<CameraManager> maker = CameraManager.class.getDeclaredConstructor(Context.class);
        maker.setAccessible(true);
        return maker.newInstance(context);
    }

    /** Android looks whether an app belongs to the user that it runs as. This is adb's. */
    private static final class Shell extends ContextWrapper {
        private static final String NAME = "com.android.shell";

        Shell(Context context) {
            super(context);
        }

        @Override
        public String getPackageName() {
            return NAME;
        }

        @Override
        public String getOpPackageName() {
            return NAME;
        }

        @Override
        public Context getApplicationContext() {
            return this;
        }

        @Override
        public AttributionSource getAttributionSource() {
            return new AttributionSource.Builder(Process.SHELL_UID).setPackageName(NAME).build();
        }

        @Override
        public int getDeviceId() {
            return 0;
        }
    }
}

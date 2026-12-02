#!/bin/bash
# Haptic Ear source - writes the Android project
set -e
mkdir -p app/src/main/java/com/sean/hapticear
cat > settings.gradle <<'HE_EOF'
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositories { google(); mavenCentral() }
}
rootProject.name = "HapticEar"
include ':app'
HE_EOF

cat > build.gradle <<'HE_EOF'
plugins { id 'com.android.application' version '8.5.2' apply false }
HE_EOF

cat > gradle.properties <<'HE_EOF'
org.gradle.jvmargs=-Xmx2g
android.useAndroidX=false
HE_EOF

cat > app/build.gradle <<'HE_EOF'
plugins { id 'com.android.application' }
android {
    namespace 'com.sean.hapticear'
    compileSdk 34
    defaultConfig {
        applicationId 'com.sean.hapticear'
        minSdk 31
        targetSdk 34
        versionCode 1
        versionName '1.0'
    }
    signingConfigs {
        he {
            storeFile file('he.jks')
            storePassword 'hapticear'
            keyAlias 'he'
            keyPassword 'hapticear'
        }
    }
    buildTypes {
        debug { signingConfig signingConfigs.he }
    }
    compileOptions {
        sourceCompatibility JavaVersion.VERSION_17
        targetCompatibility JavaVersion.VERSION_17
    }
}
HE_EOF

cat > app/src/main/AndroidManifest.xml <<'HE_EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.RECORD_AUDIO" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PROJECTION" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <uses-permission android:name="android.permission.VIBRATE" />
    <uses-feature android:name="android.hardware.gamepad" android:required="false" />
    <application
        android:label="Haptic Ear"
        android:icon="@android:drawable/sym_def_app_icon"
        android:theme="@android:style/Theme.DeviceDefault.NoActionBar">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:launchMode="singleTask"
            android:screenOrientation="portrait">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
        <service
            android:name=".HapticService"
            android:exported="false"
            android:foregroundServiceType="mediaProjection" />
    </application>
</manifest>
HE_EOF

cat > app/src/main/java/com/sean/hapticear/Haptics.java <<'HE_EOF'
package com.sean.hapticear;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.CombinedVibration;
import android.os.SystemClock;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import android.view.InputDevice;

public class Haptics {
    // settings
    public static volatile float gain = 2f, gate = 0.12f, cutoff = 150f, release = 0.15f, beatSens = 1.5f, maxPower = 1f;
    public static volatile int mode = 0; // 0 split, 1 bass, 2 beat
    public static volatile boolean swap = false, phoneVib = false;
    // live state
    public static volatile boolean running = false;
    public static volatile float inBass, inHigh, outStrong, outWeak;
    public static volatile String status = "Idle";

    private static InputDevice pad;
    private static long lastScan;

    private static boolean isPad(InputDevice d) {
        if (d == null || d.isVirtual()) return false;
        int s = d.getSources();
        return (s & InputDevice.SOURCE_GAMEPAD) == InputDevice.SOURCE_GAMEPAD
                || (s & InputDevice.SOURCE_JOYSTICK) == InputDevice.SOURCE_JOYSTICK;
    }

    public static synchronized InputDevice pad() {
        long now = SystemClock.uptimeMillis();
        if (pad == null || now - lastScan > 2000) {
            lastScan = now;
            pad = null;
            for (int id : InputDevice.getDeviceIds()) {
                InputDevice d = InputDevice.getDevice(id);
                if (isPad(d) && d.getVibratorManager().getVibratorIds().length > 0) { pad = d; break; }
            }
        }
        return pad;
    }

    public static String describePad() {
        for (int id : InputDevice.getDeviceIds()) {
            InputDevice d = InputDevice.getDevice(id);
            if (!isPad(d)) continue;
            int n = d.getVibratorManager().getVibratorIds().length;
            return d.getName() + (n > 0 ? "  |  rumble OK (" + n + " motors)" : "  |  NO rumble exposed");
        }
        return "No controller found - pair it, then press a button on it";
    }

    static int amp(float v) {
        if (v < 0.02f) return 0;
        int a = Math.round(v * 255f);
        return Math.max(1, Math.min(255, a));
    }

    public static synchronized void rumble(Context c, float strong, float weak, long ms) {
        int a1 = amp(strong), a2 = amp(weak);
        InputDevice d = pad();
        if (d != null) {
            VibratorManager vm = d.getVibratorManager();
            int[] ids = vm.getVibratorIds();
            if (ids.length == 0 || (a1 == 0 && a2 == 0)) {
                vm.cancel();
            } else if (ids.length >= 2) {
                int sId = swap ? ids[1] : ids[0];
                int wId = swap ? ids[0] : ids[1];
                CombinedVibration.ParallelCombination pc = CombinedVibration.startParallel();
                if (a1 > 0) pc.addVibrator(sId, VibrationEffect.createOneShot(ms, a1));
                if (a2 > 0) pc.addVibrator(wId, VibrationEffect.createOneShot(ms, a2));
                vm.vibrate(pc.combine());
            } else {
                vm.vibrate(CombinedVibration.createParallel(VibrationEffect.createOneShot(ms, Math.max(a1, a2))));
            }
        }
        if (phoneVib && c != null) {
            VibratorManager pm = (VibratorManager) c.getSystemService(Context.VIBRATOR_MANAGER_SERVICE);
            Vibrator v = pm.getDefaultVibrator();
            int a = Math.max(a1, a2);
            if (a > 0) v.vibrate(VibrationEffect.createOneShot(ms, a)); else v.cancel();
        }
    }

    public static void stop(Context c) {
        try {
            InputDevice d = pad();
            if (d != null) d.getVibratorManager().cancel();
            if (c != null) ((VibratorManager) c.getSystemService(Context.VIBRATOR_MANAGER_SERVICE)).getDefaultVibrator().cancel();
        } catch (Exception ignored) { }
    }

    public static void load(Context c) {
        SharedPreferences p = c.getSharedPreferences("he", 0);
        gain = p.getFloat("gain", 2f);
        gate = p.getFloat("gate", 0.12f);
        cutoff = p.getFloat("cutoff", 150f);
        release = p.getFloat("release", 0.15f);
        beatSens = p.getFloat("beat", 1.5f);
        maxPower = p.getFloat("max", 1f);
        mode = p.getInt("mode", 0);
        swap = p.getBoolean("swap", false);
        phoneVib = p.getBoolean("phone", false);
    }

    public static void save(Context c) {
        c.getSharedPreferences("he", 0).edit()
                .putFloat("gain", gain).putFloat("gate", gate).putFloat("cutoff", cutoff)
                .putFloat("release", release).putFloat("beat", beatSens).putFloat("max", maxPower)
                .putInt("mode", mode).putBoolean("swap", swap).putBoolean("phone", phoneVib)
                .apply();
    }
}
HE_EOF

cat > app/src/main/java/com/sean/hapticear/HapticService.java <<'HE_EOF'
package com.sean.hapticear;

import android.annotation.SuppressLint;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.graphics.drawable.Icon;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioPlaybackCaptureConfiguration;
import android.media.AudioRecord;
import android.media.projection.MediaProjection;
import android.media.projection.MediaProjectionManager;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.SystemClock;

public class HapticService extends Service {
    static final String CH = "haptic";
    static final int NID = 7;
    static final int FS = 48000;

    private MediaProjection mp;
    private AudioRecord rec;
    private Thread th;
    private volatile boolean go;

    @Override public IBinder onBind(Intent i) { return null; }

    @SuppressWarnings("deprecation")
    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent == null || "STOP".equals(intent.getAction())) {
            Haptics.status = "Stopped";
            stopAll();
            stopSelf();
            return START_NOT_STICKY;
        }
        // Android 14: must be in the foreground BEFORE asking for the projection
        startForeground(NID, buildNote(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION);
        releaseCapture();

        int code = intent.getIntExtra("code", 0);
        Intent data = intent.getParcelableExtra("data");
        if (data == null) { Haptics.status = "No capture permission"; stopAll(); stopSelf(); return START_NOT_STICKY; }

        MediaProjectionManager mpm = getSystemService(MediaProjectionManager.class);
        try {
            mp = mpm.getMediaProjection(code, data);
        } catch (Exception e) {
            mp = null;
            Haptics.status = "Capture refused: " + e.getMessage();
        }
        if (mp == null) { stopAll(); stopSelf(); return START_NOT_STICKY; }

        mp.registerCallback(new MediaProjection.Callback() {
            @Override public void onStop() {
                if (mp != null) { Haptics.status = "Capture ended by system"; stopAll(); stopSelf(); }
            }
        }, new Handler(Looper.getMainLooper()));

        startCapture();
        if (!Haptics.running) { stopAll(); stopSelf(); }
        return START_NOT_STICKY;
    }

    @SuppressLint("MissingPermission")
    private void startCapture() {
        try {
            AudioPlaybackCaptureConfiguration cfg = new AudioPlaybackCaptureConfiguration.Builder(mp)
                    .addMatchingUsage(AudioAttributes.USAGE_GAME)
                    .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                    .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                    .build();
            AudioFormat fmt = new AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(FS)
                    .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                    .build();
            int min = AudioRecord.getMinBufferSize(FS, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT);
            rec = new AudioRecord.Builder()
                    .setAudioFormat(fmt)
                    .setBufferSizeInBytes(Math.max(min, 4096) * 2)
                    .setAudioPlaybackCaptureConfig(cfg)
                    .build();
            if (rec.getState() != AudioRecord.STATE_INITIALIZED) {
                Haptics.status = "Audio capture failed to start";
                rec.release(); rec = null;
                return;
            }
            rec.startRecording();
        } catch (Exception e) {
            Haptics.status = "Audio error: " + e.getMessage();
            if (rec != null) { rec.release(); rec = null; }
            return;
        }
        go = true;
        Haptics.running = true;
        Haptics.status = "Listening to game audio";
        th = new Thread(this::loop, "haptic-loop");
        th.setPriority(Thread.MAX_PRIORITY);
        th.start();
    }

    static float shape(float x) {
        x *= Haptics.gain;
        float g = Haptics.gate;
        x = (x - g) / (1f - g);
        return x < 0 ? 0 : (x > 1 ? 1 : x);
    }

    private void loop() {
        short[] buf = new short[480]; // 10 ms blocks
        float lp = 0, avg = 0, prev = 0, punch = 0, envS = 0, envW = 0;
        long lastSend = 0;
        boolean wasZero = true;
        AudioRecord r0 = rec;
        while (go && r0 != null) {
            int n = r0.read(buf, 0, buf.length);
            if (n <= 0) { SystemClock.sleep(5); continue; }

            float a = (float) (1 - Math.exp(-2 * Math.PI * Haptics.cutoff / FS));
            double sb = 0, sh = 0;
            for (int i = 0; i < n; i++) {
                float x = buf[i] / 32768f;
                lp += a * (x - lp);
                float hi = x - lp;
                sb += lp * lp;
                sh += hi * hi;
            }
            float rb = (float) Math.sqrt(sb / n), rh = (float) Math.sqrt(sh / n);
            float bass = shape(rb * 4f), high = shape(rh * 3f);

            // beat: bass jumps above its running average
            avg = avg * 0.97f + rb * 0.03f;
            if (rb > avg * Haptics.beatSens && rb > prev && bass > 0) punch = 1f; else punch *= 0.85f;
            prev = rb;

            float tS, tW;
            switch (Haptics.mode) {
                case 1: tS = bass; tW = bass * 0.7f; break;
                case 2: tS = punch; tW = punch * 0.6f; break;
                default: tS = bass; tW = high;
            }
            float dt = n / (float) FS;
            float k = (float) Math.exp(-dt / Math.max(0.01f, Haptics.release));
            envS = tS > envS ? tS : envS * k + tS * (1 - k);
            envW = tW > envW ? tW : envW * k + tW * (1 - k);
            float S = envS * Haptics.maxPower, W = envW * Haptics.maxPower;

            Haptics.inBass = bass; Haptics.inHigh = high; Haptics.outStrong = S; Haptics.outWeak = W;

            long now = SystemClock.uptimeMillis();
            if (now - lastSend >= 35) {
                lastSend = now;
                boolean zero = S < 0.02f && W < 0.02f;
                try {
                    if (zero) { if (!wasZero) Haptics.stop(this); }
                    else Haptics.rumble(this, S, W, 80);
                } catch (Exception e) {
                    Haptics.status = "Rumble error: " + e.getMessage();
                }
                wasZero = zero;
            }
        }
    }

    private synchronized void releaseCapture() {
        go = false;
        Haptics.running = false;
        Thread t = th; th = null;
        if (t != null && t != Thread.currentThread()) { try { t.join(300); } catch (InterruptedException ignored) { } }
        AudioRecord r = rec; rec = null;
        if (r != null) { try { r.stop(); } catch (Exception ignored) { } r.release(); }
        MediaProjection m = mp; mp = null;
        if (m != null) { try { m.stop(); } catch (Exception ignored) { } }
        Haptics.stop(this);
        Haptics.inBass = Haptics.inHigh = Haptics.outStrong = Haptics.outWeak = 0;
    }

    private void stopAll() {
        releaseCapture();
        stopForeground(STOP_FOREGROUND_REMOVE);
    }

    @Override public void onDestroy() { releaseCapture(); super.onDestroy(); }

    private Notification buildNote() {
        NotificationManager nm = getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(CH, "Haptic Ear", NotificationManager.IMPORTANCE_LOW));
        PendingIntent stop = PendingIntent.getService(this, 1,
                new Intent(this, HapticService.class).setAction("STOP"), PendingIntent.FLAG_IMMUTABLE);
        PendingIntent open = PendingIntent.getActivity(this, 2,
                new Intent(this, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Builder(this, CH)
                .setSmallIcon(android.R.drawable.ic_media_play)
                .setContentTitle("Haptic Ear running")
                .setContentText("Game audio -> controller rumble")
                .setOngoing(true)
                .setContentIntent(open)
                .addAction(new Notification.Action.Builder((Icon) null, "STOP", stop).build())
                .build();
    }
}
HE_EOF

cat > app/src/main/java/com/sean/hapticear/MainActivity.java <<'HE_EOF'
package com.sean.hapticear;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.ColorStateList;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.media.projection.MediaProjectionConfig;
import android.media.projection.MediaProjectionManager;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.TextView;

public class MainActivity extends Activity {
    static final int REQ_PERM = 1, REQ_CAP = 2;
    static final int BG = 0xFF030A05, PANEL = 0xFF06140A, LINE = 0xFF0F3A1C, G = 0xFF39FF7A, G2 = 0xFF1FAE52, DIM = 0xFF2C6B40, LT = 0xFFC8FFD9;

    interface FSet { void set(float v); }
    interface BSet { void set(boolean v); }

    private TextView status, padTxt;
    private Button startBtn;
    private ProgressBar pB, pH, pS, pW;
    private final Button[] modeBtns = new Button[3];
    private final Handler h = new Handler(Looper.getMainLooper());
    private int tickCount = 0;

    private final Runnable tick = new Runnable() {
        @Override public void run() {
            pB.setProgress(Math.round(Haptics.inBass * 100));
            pH.setProgress(Math.round(Haptics.inHigh * 100));
            pS.setProgress(Math.round(Haptics.outStrong * 100));
            pW.setProgress(Math.round(Haptics.outWeak * 100));
            status.setText("STATUS: " + Haptics.status);
            startBtn.setText(Haptics.running ? "STOP" : "START");
            styleBtn(startBtn, Haptics.running);
            if (tickCount++ % 20 == 0) padTxt.setText("PAD: " + Haptics.describePad());
            h.postDelayed(this, 50);
        }
    };

    int dp(int v) { return Math.round(v * getResources().getDisplayMetrics().density); }

    TextView txt(String s, int sp, int color) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(sp);
        t.setTextColor(color);
        t.setTypeface(Typeface.MONOSPACE);
        t.setPadding(0, dp(3), 0, dp(3));
        return t;
    }

    void styleBtn(Button b, boolean on) {
        GradientDrawable d = new GradientDrawable();
        d.setCornerRadius(dp(5));
        d.setColor(on ? G : 0xFF0A2412);
        d.setStroke(dp(1), G2);
        b.setBackground(d);
        b.setTextColor(on ? 0xFF000000 : G);
    }

    Button btn(String s, View.OnClickListener l) {
        Button b = new Button(this);
        b.setText(s);
        b.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        b.setAllCaps(true);
        b.setOnClickListener(l);
        styleBtn(b, false);
        return b;
    }

    LinearLayout.LayoutParams weight() {
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1);
        lp.setMargins(dp(3), dp(3), dp(3), dp(3));
        return lp;
    }

    LinearLayout section(LinearLayout root, String title, boolean open) {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable d = new GradientDrawable();
        d.setCornerRadius(dp(6));
        d.setColor(PANEL);
        d.setStroke(dp(1), LINE);
        box.setBackground(d);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, -2);
        lp.setMargins(0, dp(6), 0, dp(6));
        root.addView(box, lp);

        TextView head = txt((open ? "v  " : ">  ") + title, 15, G);
        head.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        head.setPadding(dp(12), dp(10), dp(12), dp(10));
        box.addView(head);

        LinearLayout body = new LinearLayout(this);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(dp(12), 0, dp(12), dp(12));
        body.setVisibility(open ? View.VISIBLE : View.GONE);
        box.addView(body);
        head.setOnClickListener(v -> {
            boolean show = body.getVisibility() != View.VISIBLE;
            body.setVisibility(show ? View.VISIBLE : View.GONE);
            head.setText((show ? "v  " : ">  ") + title);
        });
        return body;
    }

    ProgressBar meter(LinearLayout p, String label) {
        p.addView(txt(label, 11, DIM));
        ProgressBar b = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        b.setMax(100);
        b.setProgressTintList(ColorStateList.valueOf(G));
        b.setProgressBackgroundTintList(ColorStateList.valueOf(LINE));
        p.addView(b, new LinearLayout.LayoutParams(-1, dp(18)));
        return b;
    }

    void slider(LinearLayout p, String label, float min, float max, float val, String unit, FSet set) {
        TextView t = txt("", 12, G2);
        p.addView(t);
        SeekBar s = new SeekBar(this);
        s.setMax(1000);
        s.setProgressTintList(ColorStateList.valueOf(G));
        s.setThumbTintList(ColorStateList.valueOf(G));
        s.setProgress(Math.round((val - min) / (max - min) * 1000));
        t.setText(label + "   " + fmt(val, unit));
        s.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onProgressChanged(SeekBar sb, int pr, boolean user) {
                float v = min + pr / 1000f * (max - min);
                set.set(v);
                t.setText(label + "   " + fmt(v, unit));
            }
            @Override public void onStartTrackingTouch(SeekBar sb) { }
            @Override public void onStopTrackingTouch(SeekBar sb) { Haptics.save(MainActivity.this); }
        });
        p.addView(s, new LinearLayout.LayoutParams(-1, dp(40)));
    }

    static String fmt(float v, String unit) {
        if (unit.equals("%")) return Math.round(v * 100) + "%";
        if (unit.equals("Hz")) return Math.round(v) + " Hz";
        if (unit.equals("s")) return String.format("%.2f s", v);
        if (unit.equals("x")) return String.format("%.1fx", v);
        return String.format("%.2f", v);
    }

    void check(LinearLayout p, String label, boolean val, BSet set) {
        CheckBox c = new CheckBox(this);
        c.setText(label);
        c.setTextColor(LT);
        c.setTypeface(Typeface.MONOSPACE);
        c.setButtonTintList(ColorStateList.valueOf(G));
        c.setChecked(val);
        c.setOnCheckedChangeListener((b, on) -> { set.set(on); Haptics.save(this); });
        p.addView(c);
    }

    void paintModes() {
        for (int i = 0; i < 3; i++) styleBtn(modeBtns[i], Haptics.mode == i);
    }

    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        Haptics.load(this);
        getWindow().setStatusBarColor(BG);
        getWindow().setNavigationBarColor(BG);

        ScrollView sv = new ScrollView(this);
        sv.setBackgroundColor(BG);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(12), dp(14), dp(12), dp(40));
        sv.addView(root);
        setContentView(sv);

        TextView title = txt("HAPTIC EAR", 24, G);
        title.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        root.addView(title);
        root.addView(txt("GAME AUDIO -> CONTROLLER RUMBLE // v1.0", 11, DIM));

        // RUN
        LinearLayout run = section(root, "RUN", true);
        startBtn = btn("START", v -> toggle());
        run.addView(startBtn, new LinearLayout.LayoutParams(-1, dp(56)));
        padTxt = txt("PAD: ...", 12, LT);
        run.addView(padTxt);
        status = txt("STATUS: Idle", 12, LT);
        run.addView(status);
        run.addView(txt("1. Pair controller (hold PS + Create till it flashes)\n"
                + "2. Tap START, choose ENTIRE SCREEN, tap Start\n"
                + "3. Open your game - this keeps running behind it\n"
                + "Stop from here or the notification.", 11, DIM));

        // LEVELS
        LinearLayout lv = section(root, "LEVELS", true);
        pB = meter(lv, "BASS IN");
        pH = meter(lv, "MID/HIGH IN");
        pS = meter(lv, "STRONG MOTOR (HEAVY)");
        pW = meter(lv, "WEAK MOTOR (BUZZ)");

        // TUNING
        LinearLayout tu = section(root, "HAPTIC TUNING", true);
        LinearLayout row = new LinearLayout(this);
        String[] names = {"SPLIT", "BASS", "BEAT"};
        for (int i = 0; i < 3; i++) {
            final int m = i;
            modeBtns[i] = btn(names[i], v -> { Haptics.mode = m; Haptics.save(this); paintModes(); });
            row.addView(modeBtns[i], weight());
        }
        tu.addView(row);
        paintModes();
        tu.addView(txt("SPLIT: bass=heavy, highs=buzz | BASS: both follow bass | BEAT: hits only", 11, DIM));
        slider(tu, "GAIN", 0.5f, 6f, Haptics.gain, "x", v -> Haptics.gain = v);
        slider(tu, "GATE (ignore quiet)", 0f, 0.6f, Haptics.gate, "", v -> Haptics.gate = v);
        slider(tu, "BASS CUTOFF", 60f, 300f, Haptics.cutoff, "Hz", v -> Haptics.cutoff = v);
        slider(tu, "RELEASE (decay)", 0.02f, 0.5f, Haptics.release, "s", v -> Haptics.release = v);
        slider(tu, "BEAT SENSITIVITY", 1.1f, 3f, Haptics.beatSens, "", v -> Haptics.beatSens = v);
        slider(tu, "MAX POWER", 0.1f, 1f, Haptics.maxPower, "%", v -> Haptics.maxPower = v);
        check(tu, "Swap motors (left/right)", Haptics.swap, v -> Haptics.swap = v);
        check(tu, "Also buzz the phone", Haptics.phoneVib, v -> Haptics.phoneVib = v);

        // TEST
        LinearLayout te = section(root, "CONTROLLER TEST", false);
        LinearLayout r2 = new LinearLayout(this);
        r2.addView(btn("HEAVY", v -> Haptics.rumble(this, 1f, 0f, 500)), weight());
        r2.addView(btn("BUZZ", v -> Haptics.rumble(this, 0f, 1f, 500)), weight());
        r2.addView(btn("BOTH", v -> Haptics.rumble(this, 1f, 1f, 500)), weight());
        te.addView(r2);
        te.addView(txt("If HEAVY and BUZZ feel backwards, tick Swap motors.", 11, DIM));

        askPerms();
    }

    void askPerms() {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED
                || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.RECORD_AUDIO, Manifest.permission.POST_NOTIFICATIONS}, REQ_PERM);
        }
    }

    void toggle() {
        if (Haptics.running) {
            startService(new Intent(this, HapticService.class).setAction("STOP"));
            return;
        }
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            Haptics.status = "Needs the audio permission - allow it";
            askPerms();
            return;
        }
        MediaProjectionManager mpm = getSystemService(MediaProjectionManager.class);
        Intent i = Build.VERSION.SDK_INT >= 34
                ? mpm.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
                : mpm.createScreenCaptureIntent();
        startActivityForResult(i, REQ_CAP);
    }

    @Override
    protected void onActivityResult(int rq, int rc, Intent data) {
        super.onActivityResult(rq, rc, data);
        if (rq != REQ_CAP) return;
        if (rc == RESULT_OK && data != null) {
            Haptics.status = "Starting...";
            startForegroundService(new Intent(this, HapticService.class).putExtra("code", rc).putExtra("data", data));
        } else {
            Haptics.status = "Capture permission denied";
        }
    }

    @Override protected void onResume() { super.onResume(); h.removeCallbacks(tick); h.post(tick); }
    @Override protected void onPause() { h.removeCallbacks(tick); super.onPause(); }
}
HE_EOF

# fixed signing key, so new builds install over old ones
base64 -d > app/he.jks <<'HE_EOF'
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
HE_EOF

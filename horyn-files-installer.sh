#!/usr/bin/env bash
# =============================================================================
#  Horyn Files  -  Android TV file manager  -  one-file auto installer/builder
#  Target : Android TV 11 (55" 1080p/4K)      Host : Debian 13 (x86_64)
#  Usage  : bash horyn-files-installer.sh
#  It installs everything needed, writes the full app source, builds a signed
#  APK and (optionally) installs it on your TV over the network with ADB.
# =============================================================================
set -Eeuo pipefail
trap 'echo; echo "[X] Failed at line $LINENO. Fix the message above and run the script again (it resumes where it stopped)."' ERR

say()  { printf '\n\033[1;34m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m [OK]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m [!]\033[0m %s\n' "$*"; }

SUDO=""; [ "$(id -u)" -ne 0 ] && SUDO="sudo"
BASE="$HOME/.horyn-files-build"
SDK="$BASE/android-sdk"
GRADLE_VER="8.7"
GRADLE_HOME="$BASE/gradle-$GRADLE_VER"
PROJ="$BASE/project"
KS="$BASE/horyn-release.jks"
OUT_DIR="$HOME/HorynFiles"
mkdir -p "$BASE" "$OUT_DIR"

[ "$(uname -m)" = "x86_64" ] || warn "This script is tested on x86_64 only (you have $(uname -m)); the build may fail."

say "1/7  Installing system packages (needs sudo password once)"
$SUDO apt-get update
$SUDO apt-get install -y wget unzip ca-certificates adb
if ! ls -d /usr/lib/jvm/java-17-openjdk-* >/dev/null 2>&1 && ! ls -d /usr/lib/jvm/java-21-openjdk-* >/dev/null 2>&1; then
  $SUDO apt-get install -y openjdk-17-jdk-headless || $SUDO apt-get install -y openjdk-21-jdk-headless
fi
JH="$(ls -d /usr/lib/jvm/java-17-openjdk-* 2>/dev/null | head -n1 || true)"
[ -n "$JH" ] || JH="$(ls -d /usr/lib/jvm/java-21-openjdk-* | head -n1)"
export JAVA_HOME="$JH"; export PATH="$JAVA_HOME/bin:$PATH"
ok "Java: $JAVA_HOME"

say "2/7  Android SDK command-line tools"
if [ ! -x "$SDK/cmdline-tools/latest/bin/sdkmanager" ]; then
  mkdir -p "$SDK/cmdline-tools"
  got=0
  for v in 11076708 10406996 9477386; do
    if wget -c -q --show-progress -O "$BASE/cmdtools.zip" "https://dl.google.com/android/repository/commandlinetools-linux-${v}_latest.zip"; then got=1; break; fi
  done
  [ "$got" = 1 ] || { echo "Could not download Android command-line tools (check your internet)."; exit 1; }
  rm -rf "$SDK/cmdline-tools/latest" "$SDK/cmdline-tools/cmdline-tools"
  unzip -q -o "$BASE/cmdtools.zip" -d "$SDK/cmdline-tools"
  mv "$SDK/cmdline-tools/cmdline-tools" "$SDK/cmdline-tools/latest"
fi
SDKM="$SDK/cmdline-tools/latest/bin/sdkmanager"
ok "sdkmanager ready"

say "3/7  Android platform + build tools (downloads ~200 MB the first time)"
set +o pipefail
yes | "$SDKM" --sdk_root="$SDK" --licenses >/dev/null 2>&1 || true
set -o pipefail
"$SDKM" --sdk_root="$SDK" "platforms;android-34" "build-tools;34.0.0" "platform-tools"
export ANDROID_HOME="$SDK"; export ANDROID_SDK_ROOT="$SDK"
ok "Android SDK 34 installed"

say "4/7  Gradle $GRADLE_VER"
if [ ! -x "$GRADLE_HOME/bin/gradle" ]; then
  wget -c -q --show-progress -O "$BASE/gradle.zip" "https://services.gradle.org/distributions/gradle-${GRADLE_VER}-bin.zip"
  unzip -q -o "$BASE/gradle.zip" -d "$BASE"
fi
ok "Gradle ready"

say "5/7  Writing the Horyn Files source code"
rm -rf "$PROJ"; mkdir -p "$PROJ"
w() { mkdir -p "$(dirname "$PROJ/$1")"; cat > "$PROJ/$1"; }
w 'app/build.gradle.kts' <<'HORYN_EOF'
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.horyn.files"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.horyn.files"
        minSdk = 23
        // Target 29 keeps classic (legacy) storage access, so USB drives and all folders are readable on Android TV 11.
        targetSdk = 29
        versionCode = 1
        versionName = "1.0"
    }

    signingConfigs {
        create("horyn") {
            val ks = project.findProperty("ksPath") as String?
            if (ks != null) {
                storeFile = file(ks)
                storePassword = "horynfiles"
                keyAlias = "horyn"
                keyPassword = "horynfiles"
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.getByName("horyn")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
    lint { abortOnError = false; checkReleaseBuilds = false }
}

dependencies {
    implementation("androidx.core:core-ktx:1.12.0")
    implementation("androidx.recyclerview:recyclerview:1.3.2")
}
HORYN_EOF
w 'app/src/main/AndroidManifest.xml' <<'HORYN_EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">

    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" />
    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" />
    <uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE" />
    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />
    <uses-permission android:name="android.permission.QUERY_ALL_PACKAGES" />

    <uses-feature android:name="android.software.leanback" android:required="false" />
    <uses-feature android:name="android.hardware.touchscreen" android:required="false" />
    <uses-feature android:name="android.hardware.usb.host" android:required="false" />

    <application
        android:allowBackup="false"
        android:banner="@drawable/banner"
        android:icon="@drawable/ic_launcher"
        android:label="@string/app_name"
        android:largeHeap="true"
        android:requestLegacyExternalStorage="true"
        android:supportsRtl="true"
        android:theme="@style/AppTheme">

        <activity
            android:name=".MainActivity"
            android:configChanges="keyboard|keyboardHidden|navigation|orientation|screenSize|uiMode|density|locale|layoutDirection"
            android:exported="true"
            android:launchMode="singleTask"
            android:screenOrientation="landscape">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
                <category android:name="android.intent.category.LEANBACK_LAUNCHER" />
            </intent-filter>
        </activity>

        <provider
            android:name="androidx.core.content.FileProvider"
            android:authorities="${applicationId}.fp"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/file_paths" />
        </provider>
    </application>
</manifest>
HORYN_EOF
w 'app/src/main/java/com/horyn/files/MainActivity.kt' <<'HORYN_EOF'
package com.horyn.files

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.StateListDrawable
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.os.storage.StorageManager
import android.provider.Settings
import android.text.TextUtils
import android.text.format.Formatter
import android.util.LruCache
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.MimeTypeMap
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.core.content.FileProvider
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

val VIDEO_EXT = setOf("mp4", "mkv", "avi", "mov", "wmv", "flv", "webm", "ts", "m4v", "3gp", "mpg", "mpeg", "m2ts", "mts", "vob", "ogv")
val IMAGE_EXT = setOf("jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "heif", "avif", "tif", "tiff")
val AUDIO_EXT = setOf("mp3", "flac", "wav", "aac", "m4a", "ogg", "opus", "wma", "amr", "mid", "ape")
val DOC_EXT = setOf("pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "epub", "csv", "odt", "ods", "rtf", "md", "json", "xml", "log", "srt")

class RowVH(
    val row: LinearLayout, val ic: IconView, val th: ImageView,
    val name: TextView, val meta: TextView, val size: TextView
) : RecyclerView.ViewHolder(row)

class AppVH(val box: LinearLayout, val img: ImageView, val label: TextView) : RecyclerView.ViewHolder(box)

data class Vol(val label: String, val dir: File, val removable: Boolean, val total: Long, val free: Long)
data class Side(val id: String, val label: String, val icon: String)
data class Tile(val id: String, val label: String, val icon: String, val color: String)
data class AppItem(val label: String, val pkg: String, val icon: Drawable, val intent: Intent)

class MainActivity : Activity() {

    private val ui = Handler(Looper.getMainLooper())
    private val io = Executors.newFixedThreadPool(3)
    private val thumbIo = Executors.newFixedThreadPool(2)
    private val thumbs = LruCache<String, Bitmap>(150)
    private lateinit var prefs: SharedPreferences
    private lateinit var content: FrameLayout
    private lateinit var clockView: TextView
    private lateinit var footLeft: TextView
    private val sideViews = LinkedHashMap<String, LinearLayout>()
    private val sideChevrons = HashMap<String, View>()

    private val MP = ViewGroup.LayoutParams.MATCH_PARENT
    private val WC = ViewGroup.LayoutParams.WRAP_CONTENT
    private var W = 1920
    private var mode = "home"
    private var cur: File? = null
    private var reloader: () -> Unit = {}
    private var screenToken = 0
    private var clip: File? = null
    private var clipCut = false
    private var sortMode = 0
    private var showHidden = false
    private val favs = LinkedHashSet<String>()
    private val sortNames = arrayOf("Name", "Date", "Size")
    private val dateFmt = SimpleDateFormat("yyyy-MM-dd  HH:mm", Locale.getDefault())

    // ---------------------------------------------------------------- helpers

    private fun s(v: Int): Int = (v * W / 1920f).toInt()
    private fun col(h: String): Int = Color.parseColor(h)
    private fun toast(t: String) = Toast.makeText(this, t, Toast.LENGTH_SHORT).show()
    private fun fmt(v: Long): String = Formatter.formatFileSize(this, v)
    private fun lpTop(px: Int) = LinearLayout.LayoutParams(MP, WC).apply { topMargin = s(px) }

    private fun tv(text: String, size: Int, color: String = "#FFFFFF", bold: Boolean = false): TextView =
        TextView(this).apply {
            this.text = text
            setTextSize(TypedValue.COMPLEX_UNIT_PX, s(size).toFloat())
            setTextColor(col(color))
            if (bold) setTypeface(Typeface.DEFAULT_BOLD)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            includeFontPadding = false
        }

    private fun shape(fill: String, stroke: String, sw: Int, r: Int) = GradientDrawable().apply {
        cornerRadius = s(r).toFloat()
        setColor(col(fill))
        setStroke(Math.max(1, s(sw)), col(stroke))
    }

    private fun tvBg(r: Int): StateListDrawable = StateListDrawable().apply {
        addState(intArrayOf(android.R.attr.state_focused), shape("#40407BFF", "#FF5B9BFF", 4, r))
        addState(intArrayOf(android.R.attr.state_selected), shape("#26407BFF", "#CC4C8DFF", 3, r))
        addState(intArrayOf(), shape("#14FFFFFF", "#12FFFFFF", 1, r))
    }

    private fun focusable(v: View, r: Int, scale: Boolean = true): View {
        v.isFocusable = true
        v.isClickable = true
        v.background = tvBg(r)
        v.setOnFocusChangeListener { x, f ->
            if (scale) x.animate().scaleX(if (f) 1.04f else 1f).scaleY(if (f) 1.04f else 1f).setDuration(110).start()
        }
        return v
    }

    // ---------------------------------------------------------------- lifecycle

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        val dm = resources.displayMetrics
        W = Math.max(dm.widthPixels, dm.heightPixels)
        prefs = getSharedPreferences("horyn", MODE_PRIVATE)
        sortMode = prefs.getInt("sort", 0)
        showHidden = prefs.getBoolean("hidden", false)
        prefs.getStringSet("favs", null)?.let { favs.addAll(it) }

        buildUi()
        if (!hasPerm()) requestPerm()
        showHome()

        val f1 = IntentFilter().apply {
            addAction(Intent.ACTION_MEDIA_MOUNTED)
            addAction(Intent.ACTION_MEDIA_UNMOUNTED)
            addAction(Intent.ACTION_MEDIA_EJECT)
            addAction(Intent.ACTION_MEDIA_REMOVED)
            addAction(Intent.ACTION_MEDIA_BAD_REMOVAL)
            addDataScheme("file")
        }
        val f2 = IntentFilter().apply {
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        registerReceiver(volRcv, f1)
        registerReceiver(volRcv, f2)
        ui.post(tick)
    }

    override fun onResume() {
        super.onResume()
        if (mode == "home") showHome()
    }

    override fun onDestroy() {
        ui.removeCallbacksAndMessages(null)
        try { unregisterReceiver(volRcv) } catch (e: Exception) { }
        io.shutdownNow()
        thumbIo.shutdownNow()
        super.onDestroy()
    }

    private val tick = object : Runnable {
        override fun run() {
            clockView.text = android.text.format.DateFormat.getTimeFormat(this@MainActivity).format(Date())
            ui.postDelayed(this, 15000)
        }
    }

    private val volRcv = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            when (i.action) {
                Intent.ACTION_MEDIA_MOUNTED -> toast("USB drive ready")
                Intent.ACTION_MEDIA_UNMOUNTED, Intent.ACTION_MEDIA_EJECT,
                Intent.ACTION_MEDIA_REMOVED, Intent.ACTION_MEDIA_BAD_REMOVAL -> toast("USB drive removed")
            }
            ui.removeCallbacks(refreshRun)
            ui.postDelayed(refreshRun, 1200)
        }
    }

    private val refreshRun = Runnable {
        val c = cur
        if (mode == "home") showHome()
        else if (mode == "folder" && c != null && c.listFiles() == null) {
            toast("Drive no longer available")
            showHome()
        }
        updateFooter()
    }

    private fun hasPerm() = checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED

    private fun requestPerm() {
        requestPermissions(arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE, Manifest.permission.WRITE_EXTERNAL_STORAGE), 7)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        showHome()
    }

    override fun onBackPressed() {
        when (mode) {
            "home" -> super.onBackPressed()
            "folder" -> {
                val c = cur
                val parent = c?.parentFile
                if (c == null || parent == null || volumes().any { it.dir.path == c.path } || !parent.canRead()) showHome()
                else showFolder(parent)
            }
            else -> showHome()
        }
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_MENU) {
            if (mode == "folder") folderMenu() else showMore()
            return true
        }
        return super.onKeyUp(keyCode, event)
    }

    // ---------------------------------------------------------------- frame UI

    private fun buildUi() {
        val root = FrameLayout(this)
        root.addView(BgView(this), FrameLayout.LayoutParams(MP, MP))
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(s(64), s(34), s(64), s(20))
        }
        root.addView(column, FrameLayout.LayoutParams(MP, MP))
        column.addView(buildHeader(), LinearLayout.LayoutParams(MP, s(120)))
        val body = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        column.addView(body, LinearLayout.LayoutParams(MP, 0, 1f))
        body.addView(buildSidebar(), LinearLayout.LayoutParams(s(390), MP))
        content = FrameLayout(this)
        body.addView(content, LinearLayout.LayoutParams(0, MP, 1f).apply { leftMargin = s(56) })
        column.addView(buildFooter(), LinearLayout.LayoutParams(MP, s(60)))
        setContentView(root)
    }

    private fun iconBtn(path: String, onClick: () -> Unit): View {
        val v = IconView(this, path, col("#E6E8EB")).apply { setPadding(s(16), s(16), s(16), s(16)) }
        focusable(v, 40)
        v.setOnClickListener { onClick() }
        return v
    }

    private fun divider(): View = View(this).apply { setBackgroundColor(col("#33FFFFFF")) }

    private fun buildHeader(): View {
        val h = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        val logo = FrameLayout(this)
        logo.addView(IconView(this, P.FOLDER, col("#3A3E46")), FrameLayout.LayoutParams(s(100), s(100)))
        logo.addView(
            IconView(this, P.H, col("#F2F4F7")).apply { setPadding(s(26), s(32), s(26), s(18)) },
            FrameLayout.LayoutParams(s(100), s(100))
        )
        h.addView(logo, LinearLayout.LayoutParams(s(100), s(100)))
        h.addView(tv("Horyn", 58, "#FFFFFF", true), LinearLayout.LayoutParams(WC, WC).apply { leftMargin = s(26) })
        val files = tv(" Files", 58, "#9AA0A6")
        files.setTypeface(Typeface.create("sans-serif-light", Typeface.NORMAL))
        h.addView(files, LinearLayout.LayoutParams(WC, WC))
        h.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
        h.addView(iconBtn(P.SEARCH) { searchDialog() }, LinearLayout.LayoutParams(s(74), s(74)))
        h.addView(divider(), LinearLayout.LayoutParams(2, s(44)).apply { leftMargin = s(20); rightMargin = s(20) })
        h.addView(iconBtn(P.GEAR) { showMore() }, LinearLayout.LayoutParams(s(74), s(74)))
        h.addView(divider(), LinearLayout.LayoutParams(2, s(44)).apply { leftMargin = s(20); rightMargin = s(28) })
        clockView = tv("", 38, "#FFFFFF")
        h.addView(clockView, LinearLayout.LayoutParams(WC, WC))
        return h
    }

    private fun buildSidebar(): View {
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(s(14), s(14), s(14), s(14))
            background = shape("#990F1115", "#22FFFFFF", 1, 34)
        }
        val items = listOf(
            Side("home", "Home", P.HOME), Side("usb", "USB Storage", P.USB), Side("downloads", "Downloads", P.DOWNLOAD),
            Side("favorites", "Favorites", P.STAR), Side("videos", "Videos", P.PLAY), Side("images", "Images", P.IMAGE),
            Side("apps", "Apps", P.APPS), Side("music", "Music", P.MUSIC), Side("documents", "Documents", P.DOC),
            Side("more", "More", P.MORE)
        )
        for (sd in items) {
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(s(28), 0, s(22), 0)
            }
            row.addView(IconView(this, sd.icon, col("#C9CDD3")), LinearLayout.LayoutParams(s(44), s(44)))
            row.addView(tv(sd.label, 30, "#F1F3F5"), LinearLayout.LayoutParams(0, WC, 1f).apply { leftMargin = s(26) })
            val chev = IconView(this, P.CHEV, col("#FFFFFF"))
            chev.visibility = View.INVISIBLE
            row.addView(chev, LinearLayout.LayoutParams(s(36), s(36)))
            focusable(row, 24, false)
            val id = sd.id
            row.setOnClickListener { navigate(id) }
            sideViews[id] = row
            sideChevrons[id] = chev
            panel.addView(row, LinearLayout.LayoutParams(MP, 0, 1f).apply { topMargin = s(3); bottomMargin = s(3) })
        }
        return panel
    }

    private fun buildFooter(): View {
        val f = FrameLayout(this)
        f.addView(divider(), FrameLayout.LayoutParams(MP, 2, Gravity.TOP))
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        row.addView(IconView(this, P.USB, col("#8A9099")), LinearLayout.LayoutParams(s(34), s(34)).apply { leftMargin = s(8) })
        footLeft = tv("", 24, "#B4BAC2")
        row.addView(footLeft, LinearLayout.LayoutParams(WC, WC).apply { leftMargin = s(20) })
        row.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
        row.addView(tv("\u25CF ", 22, "#4C8DFF"), LinearLayout.LayoutParams(WC, WC))
        row.addView(tv("Horyn Files", 26, "#FFFFFF"), LinearLayout.LayoutParams(WC, WC))
        row.addView(tv("  v1.0", 22, "#8A9099"), LinearLayout.LayoutParams(WC, WC))
        f.addView(row, FrameLayout.LayoutParams(MP, MP))
        return f
    }

    private fun updateFooter() {
        val v = volumes().firstOrNull()
        footLeft.text = if (v != null && v.total > 0) "Total Space: ${fmt(v.total)}      |      Free Space: ${fmt(v.free)}" else ""
    }

    private fun setScreen(id: String, m: String, v: View, reload: () -> Unit) {
        mode = m
        reloader = reload
        if (m != "folder") cur = null
        content.removeAllViews()
        content.addView(v, FrameLayout.LayoutParams(MP, MP))
        for ((k, r) in sideViews) {
            r.isSelected = (k == id)
            sideChevrons[k]?.visibility = if (k == id) View.VISIBLE else View.INVISIBLE
        }
        v.post { v.requestFocus() }
        updateFooter()
    }

    // ---------------------------------------------------------------- navigation

    private fun downloadsDir(): File {
        val d = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        d.mkdirs()
        return d
    }

    private fun navigate(id: String) {
        when (id) {
            "home" -> showHome()
            "usb" -> {
                val u = volumes().filter { it.removable }
                when {
                    u.isEmpty() -> toast("No USB drive connected")
                    u.size == 1 -> showFolder(u[0].dir)
                    else -> { showHome(); toast("Choose a drive") }
                }
            }
            "downloads" -> showFolder(downloadsDir())
            "favorites" -> showFavorites()
            "videos" -> showCategory("videos", "Videos", VIDEO_EXT)
            "images" -> showCategory("images", "Images", IMAGE_EXT)
            "music" -> showCategory("music", "Music", AUDIO_EXT)
            "documents" -> showCategory("documents", "Documents", DOC_EXT)
            "apps" -> showApps()
            "more" -> showMore()
        }
    }

    // ---------------------------------------------------------------- storage

    private fun volumes(): List<Vol> {
        val out = ArrayList<Vol>()
        val seen = HashSet<String>()
        fun add(label: String, d: File, removable: Boolean, force: Boolean) {
            val p = try { d.canonicalPath } catch (e: Exception) { d.path }
            if (seen.contains(p)) return
            if (!force && (!d.exists() || d.listFiles() == null)) return
            seen.add(p)
            var total = 0L
            var free = 0L
            try {
                val st = StatFs(d.path)
                total = st.totalBytes
                free = st.availableBytes
            } catch (e: Exception) { }
            out.add(Vol(label, d, removable, total, free))
        }
        add("Internal Storage", Environment.getExternalStorageDirectory(), false, true)
        try {
            val sm = getSystemService(Context.STORAGE_SERVICE) as StorageManager
            for (v in sm.storageVolumes) {
                if (v.isPrimary) continue
                val st = v.state
                if (st != Environment.MEDIA_MOUNTED && st != Environment.MEDIA_MOUNTED_READ_ONLY) continue
                var d: File? = if (Build.VERSION.SDK_INT >= 30) v.directory else null
                if (d == null) {
                    val uuid = v.uuid
                    if (uuid != null) d = File("/storage/" + uuid)
                }
                if (d != null) {
                    var label = v.getDescription(this)
                    if (label.isNullOrBlank()) label = "USB Storage"
                    add(label, d, v.isRemovable, false)
                }
            }
        } catch (e: Exception) { }
        try {
            File("/storage").listFiles()?.forEach { f ->
                val n = f.name
                if (n != "emulated" && n != "self" && f.isDirectory && f.canRead()) add("USB Storage ($n)", f, true, false)
            }
        } catch (e: Exception) { }
        return out
    }

    private fun usbUnsupported(): Boolean {
        return try {
            val um = getSystemService(Context.USB_SERVICE) as UsbManager
            val devs = um.deviceList.values.count { d ->
                (0 until d.interfaceCount).any { d.getInterface(it).interfaceClass == UsbConstants.USB_CLASS_MASS_STORAGE }
            }
            devs > volumes().count { it.removable }
        } catch (e: Exception) { false }
    }

    // ---------------------------------------------------------------- HOME

    private fun storageCard(v: Vol): View {
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(s(28), s(20), s(28), s(20))
        }
        focusable(card, 28)
        val color = if (v.removable) "#34D399" else "#3B82F6"
        card.addView(
            IconView(this, if (v.removable) P.USB else P.FOLDER, col(if (v.removable) "#C7CCD4" else "#3B82F6")),
            LinearLayout.LayoutParams(s(96), s(96))
        )
        val c = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        c.addView(tv(v.label, 32, "#FFFFFF", true))
        val used = Math.max(0L, v.total - v.free)
        c.addView(tv("${fmt(used)} / ${fmt(v.total)}", 27, "#AEB4BC"), lpTop(8))
        val frac = if (v.total > 0) used.toFloat() / v.total.toFloat() else 0f
        c.addView(BarView(this, frac, col(color)), LinearLayout.LayoutParams(MP, s(14)).apply { topMargin = s(16) })
        card.addView(c, LinearLayout.LayoutParams(0, WC, 1f).apply { leftMargin = s(24) })
        card.setOnClickListener { showFolder(v.dir) }
        return card
    }

    private fun showHome() {
        cur = null
        val vols = volumes()
        val sv = ScrollView(this).apply {
            isVerticalScrollBarEnabled = false
            isFillViewport = true
            clipToPadding = false
            clipChildren = false
        }
        val frame = FrameLayout(this).apply { clipChildren = false; clipToPadding = false }
        val logo = FrameLayout(this)
        logo.addView(IconView(this, P.FOLDER, col("#2C3036")), FrameLayout.LayoutParams(s(300), s(300)))
        logo.addView(
            IconView(this, P.H, col("#E9ECF1")).apply { setPadding(s(72), s(92), s(72), s(56)) },
            FrameLayout.LayoutParams(s(300), s(300))
        )
        frame.addView(logo, FrameLayout.LayoutParams(s(300), s(300), Gravity.END or Gravity.CENTER_VERTICAL))

        val colm = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            clipChildren = false
            setPadding(s(12), s(8), s(12), s(12))
        }
        colm.addView(tv("Home", 68, "#FFFFFF", true))
        colm.addView(tv("Your files, always with you.", 32, "#9AA0A6"), lpTop(8))

        val hs = HorizontalScrollView(this).apply {
            isHorizontalScrollBarEnabled = false
            clipChildren = false
            clipToPadding = false
            setPadding(0, s(14), 0, s(14))
        }
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; clipChildren = false }
        for (v in vols) row.addView(storageCard(v), LinearLayout.LayoutParams(s(470), s(170)).apply { rightMargin = s(24) })
        hs.addView(row)
        colm.addView(hs, lpTop(26))

        if (usbUnsupported()) {
            val w = tv("A USB drive is connected but Android could not mount it. Its file system may be unsupported - try exFAT or FAT32.", 24, "#FBBF24")
            w.maxLines = 2
            w.setPadding(s(22), s(14), s(22), s(14))
            w.background = shape("#22FBBF24", "#55FBBF24", 1, 18)
            colm.addView(w, lpTop(4))
        }

        colm.addView(tv("Quick Access", 38, "#FFFFFF", true), lpTop(26))
        val tiles = listOf(
            Tile("home", "Home", P.FOLDER, "#3B82F6"), Tile("downloads", "Downloads", P.DOWNLOAD, "#34D399"),
            Tile("favorites", "Favorites", P.STAR, "#FBBF24"), Tile("videos", "Videos", P.PLAY, "#8B5CF6"),
            Tile("images", "Images", P.IMAGE, "#A855F7"), Tile("apps", "Apps", P.APPS, "#34D399"),
            Tile("music", "Music", P.MUSIC, "#3B82F6"), Tile("documents", "Documents", P.DOC, "#D1D5DB")
        )
        for (r in 0 until 2) {
            val rl = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; clipChildren = false }
            for (c in 0 until 4) {
                val t = tiles[r * 4 + c]
                val tile = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER }
                tile.addView(IconView(this, t.icon, col(t.color)), LinearLayout.LayoutParams(s(64), s(64)))
                tile.addView(tv(t.label, 28, "#F1F3F5"), lpTop(10))
                focusable(tile, 26)
                tile.setOnClickListener {
                    if (t.id == "home") showFolder(Environment.getExternalStorageDirectory()) else navigate(t.id)
                }
                rl.addView(tile, LinearLayout.LayoutParams(s(228), s(142)).apply { rightMargin = s(16); topMargin = s(16) })
            }
            colm.addView(rl)
        }
        frame.addView(colm, FrameLayout.LayoutParams(s(1040), WC))
        sv.addView(frame, ViewGroup.LayoutParams(MP, WC))
        setScreen("home", "home", sv) { showHome() }
    }

    // ---------------------------------------------------------------- file lists

    private fun typeOf(f: File): String {
        if (f.isDirectory) return "dir"
        val e = f.extension.lowercase(Locale.ROOT)
        return when {
            VIDEO_EXT.contains(e) -> "video"
            IMAGE_EXT.contains(e) -> "image"
            AUDIO_EXT.contains(e) -> "audio"
            DOC_EXT.contains(e) -> "doc"
            e == "apk" -> "apk"
            else -> "file"
        }
    }

    private fun iconFor(f: File): Pair<String, String> = when (typeOf(f)) {
        "dir" -> Pair(P.FOLDER, "#4C8DFF")
        "video" -> Pair(P.PLAY, "#A78BFA")
        "image" -> Pair(P.IMAGE, "#C084FC")
        "audio" -> Pair(P.MUSIC, "#60A5FA")
        "doc" -> Pair(P.DOC, "#D1D5DB")
        "apk" -> Pair(P.APPS, "#34D399")
        else -> Pair(P.FILE, "#9CA3AF")
    }

    private fun listDir(d: File): List<File> {
        val all = d.listFiles() ?: return emptyList()
        val cmp = Comparator<File> { a, b ->
            if (a.isDirectory != b.isDirectory) (if (a.isDirectory) -1 else 1)
            else when (sortMode) {
                1 -> b.lastModified().compareTo(a.lastModified())
                2 -> b.length().compareTo(a.length())
                else -> a.name.compareTo(b.name, true)
            }
        }
        return all.filter { showHidden || !it.name.startsWith(".") }.sortedWith(cmp)
    }

    private fun scan(roots: List<File>, pred: (File) -> Boolean, includeDirs: Boolean): List<File> {
        val out = ArrayList<File>()
        val volRoots = volumes().map { it.dir.path }.toSet()
        val stack = ArrayList<File>(roots)
        while (stack.isNotEmpty() && out.size < 5000) {
            val d = stack.removeAt(stack.size - 1)
            val kids = d.listFiles() ?: continue
            for (k in kids) {
                val n = k.name
                if (n.startsWith(".")) continue
                if (k.isDirectory) {
                    if (n == "Android" && volRoots.contains(d.path)) continue
                    if (n == "LOST.DIR" || n == "System Volume Information" || n == "\$RECYCLE.BIN") continue
                    if (includeDirs && pred(k)) out.add(k)
                    stack.add(k)
                } else if (pred(k)) out.add(k)
            }
        }
        return out
    }

    private fun listScreen(
        sideId: String, m: String, title: String, sub: String, chips: Boolean, showPath: Boolean,
        reload: () -> Unit, loader: () -> List<File>
    ) {
        val token = ++screenToken
        val colm = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; clipChildren = false }
        colm.addView(tv(title, 56, "#FFFFFF", true))
        val subV = tv(sub, 25, "#9AA0A6")
        colm.addView(subV, lpTop(8))
        if (chips) colm.addView(chipRow(), lpTop(14))
        val adapter = FileAdapter(showPath)
        val rv = RecyclerView(this).apply {
            layoutManager = LinearLayoutManager(this@MainActivity)
            this.adapter = adapter
            clipToPadding = false
            setPadding(0, s(14), 0, s(14))
            itemAnimator = null
            setHasFixedSize(true)
        }
        val empty = tv("Loading\u2026", 32, "#9AA0A6")
        val box = FrameLayout(this)
        box.addView(rv, FrameLayout.LayoutParams(MP, MP))
        box.addView(empty, FrameLayout.LayoutParams(WC, WC, Gravity.CENTER))
        colm.addView(box, LinearLayout.LayoutParams(MP, 0, 1f))
        setScreen(sideId, m, colm, reload)
        io.execute {
            val res: List<File> = try { loader() } catch (e: Exception) { emptyList() }
            ui.post {
                if (token == screenToken) {
                    adapter.items = res
                    adapter.notifyDataSetChanged()
                    empty.text = "Nothing here"
                    empty.visibility = if (res.isEmpty()) View.VISIBLE else View.GONE
                    subV.text = sub + (if (res.isNotEmpty()) "   \u2022   ${res.size} items" else "")
                    if (res.isNotEmpty()) rv.postDelayed({ rv.findViewHolderForAdapterPosition(0)?.itemView?.requestFocus() }, 90)
                }
            }
        }
    }

    private fun chipRow(): View {
        val r = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            clipChildren = false
            setPadding(s(4), s(6), 0, s(6))
        }
        fun chip(t: String, a: () -> Unit) {
            val v = tv(t, 26, "#E6E8EB").apply {
                setPadding(s(26), s(12), s(26), s(12))
                gravity = Gravity.CENTER
            }
            focusable(v, 30)
            v.setOnClickListener { a() }
            r.addView(v, LinearLayout.LayoutParams(WC, WC).apply { rightMargin = s(16) })
        }
        chip("+ New Folder") { newFolder() }
        chip("Paste") { pasteHere() }
        chip("Sort: " + sortNames[sortMode]) { cycleSort() }
        chip(if (showHidden) "Hidden: On" else "Hidden: Off") { toggleHidden() }
        return r
    }

    private fun showFolder(dir: File) {
        cur = dir
        val vols = volumes()
        val dl = downloadsDir().path
        val sideId = when {
            vols.any { it.removable && dir.path.startsWith(it.dir.path) } -> "usb"
            dir.path.startsWith(dl) -> "downloads"
            else -> "home"
        }
        val title = vols.firstOrNull { it.dir.path == dir.path }?.label ?: dir.name
        listScreen(sideId, "folder", title, dir.path, true, false, { showFolder(dir) }) { listDir(dir) }
    }

    private fun showCategory(id: String, title: String, exts: Set<String>) {
        val roots = volumes().map { it.dir }
        listScreen(id, "cat", title, "All drives", false, true, { showCategory(id, title, exts) }) {
            scan(roots, { f -> exts.contains(f.extension.lowercase(Locale.ROOT)) }, false).sortedByDescending { it.lastModified() }
        }
    }

    private fun showFavorites() {
        listScreen("favorites", "fav", "Favorites", "Long-press any file or folder to add it here", false, true, { showFavorites() }) {
            favs.map { File(it) }.filter { it.exists() }
        }
    }

    private fun searchDialog() {
        prompt("Search files", "") { q -> showSearch(q, null) }
    }

    private fun showSearch(q: String, roots0: List<File>?) {
        val c = cur
        val roots = roots0 ?: (if (mode == "folder" && c != null) listOf(c) else volumes().map { it.dir })
        listScreen("home", "search", "Search: $q", if (roots.size == 1) roots[0].path else "All drives", false, true, { showSearch(q, roots) }) {
            scan(roots, { f -> f.name.contains(q, true) }, true)
        }
    }

    // ---------------------------------------------------------------- adapters

    private fun loadThumb(f: File, iv: ImageView) {
        val key = f.path
        iv.tag = key
        val c = thumbs.get(key)
        if (c != null) { iv.setImageBitmap(c); return }
        iv.setImageDrawable(null)
        thumbIo.execute {
            try {
                val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(key, o)
                var ss = 1
                val target = s(120)
                while (o.outWidth / (ss * 2) >= target && o.outHeight / (ss * 2) >= target) ss *= 2
                val o2 = BitmapFactory.Options().apply { inSampleSize = ss }
                val bm = BitmapFactory.decodeFile(key, o2)
                if (bm != null) {
                    thumbs.put(key, bm)
                    ui.post { if (iv.tag == key) iv.setImageBitmap(bm) }
                }
            } catch (e: Throwable) { }
        }
    }

    inner class FileAdapter(private val showPath: Boolean) : RecyclerView.Adapter<RowVH>() {
        var items: List<File> = emptyList()

        override fun getItemCount() = items.size

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RowVH {
            val row = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(s(24), 0, s(28), 0)
            }
            row.layoutParams = RecyclerView.LayoutParams(MP, s(84)).apply { bottomMargin = s(6) }
            focusable(row, 18, false)
            val box = FrameLayout(this@MainActivity)
            val ic = IconView(this@MainActivity, P.FILE, Color.WHITE)
            val th = ImageView(this@MainActivity).apply { scaleType = ImageView.ScaleType.CENTER_CROP; visibility = View.GONE }
            box.addView(ic, FrameLayout.LayoutParams(s(46), s(46), Gravity.CENTER))
            box.addView(th, FrameLayout.LayoutParams(s(62), s(62), Gravity.CENTER))
            row.addView(box, LinearLayout.LayoutParams(s(66), s(66)))
            val name = tv("", 30, "#FFFFFF")
            row.addView(name, LinearLayout.LayoutParams(0, WC, 1f).apply { leftMargin = s(22) })
            val meta = tv("", 23, "#8A9099")
            meta.gravity = Gravity.END
            row.addView(meta, LinearLayout.LayoutParams(s(420), WC).apply { leftMargin = s(16) })
            val size = tv("", 25, "#B4BAC2")
            size.gravity = Gravity.END
            row.addView(size, LinearLayout.LayoutParams(s(150), WC).apply { leftMargin = s(12) })
            return RowVH(row, ic, th, name, meta, size)
        }

        override fun onBindViewHolder(h: RowVH, pos: Int) {
            val f = items[pos]
            h.name.text = f.name
            h.meta.text = if (showPath) (f.parent ?: "") else dateFmt.format(Date(f.lastModified()))
            h.size.text = if (f.isDirectory) "" else fmt(f.length())
            val ic = iconFor(f)
            h.ic.set(ic.first, col(ic.second))
            if (typeOf(f) == "image") {
                h.th.visibility = View.VISIBLE
                loadThumb(f, h.th)
            } else {
                h.th.tag = null
                h.th.visibility = View.GONE
            }
            h.row.setOnClickListener { if (f.isDirectory) showFolder(f) else openFile(f) }
            h.row.setOnLongClickListener { showMenu(f); true }
            h.row.setOnKeyListener { _, k, e ->
                if (k == KeyEvent.KEYCODE_MENU && e.action == KeyEvent.ACTION_UP) { showMenu(f); true } else false
            }
        }
    }

    // ---------------------------------------------------------------- APPS

    private fun showApps() {
        val token = ++screenToken
        val colm = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; clipChildren = false }
        colm.addView(tv("Apps", 56, "#FFFFFF", true))
        colm.addView(tv("Press OK to launch  \u2022  hold OK for app info / uninstall", 25, "#9AA0A6"), lpTop(8))
        val rv = RecyclerView(this).apply {
            layoutManager = GridLayoutManager(this@MainActivity, 6)
            clipToPadding = false
            setPadding(s(4), s(18), s(4), s(14))
            itemAnimator = null
        }
        val box = FrameLayout(this)
        box.addView(rv, FrameLayout.LayoutParams(MP, MP))
        val loading = tv("Loading\u2026", 32, "#9AA0A6")
        box.addView(loading, FrameLayout.LayoutParams(WC, WC, Gravity.CENTER))
        colm.addView(box, LinearLayout.LayoutParams(MP, 0, 1f))
        setScreen("apps", "apps", colm) { showApps() }
        io.execute {
            val pm = packageManager
            val list = ArrayList<AppItem>()
            try {
                for (ai in pm.getInstalledApplications(0)) {
                    if (ai.packageName == packageName) continue
                    val intent = pm.getLeanbackLaunchIntentForPackage(ai.packageName) ?: pm.getLaunchIntentForPackage(ai.packageName)
                    if (intent != null) list.add(AppItem(ai.loadLabel(pm).toString(), ai.packageName, ai.loadIcon(pm), intent))
                }
            } catch (e: Exception) { }
            list.sortBy { it.label.lowercase() }
            ui.post {
                if (token == screenToken) {
                    loading.visibility = View.GONE
                    rv.adapter = AppAdapter(list)
                    if (list.isNotEmpty()) rv.postDelayed({ rv.findViewHolderForAdapterPosition(0)?.itemView?.requestFocus() }, 120)
                }
            }
        }
    }

    inner class AppAdapter(private val items: List<AppItem>) : RecyclerView.Adapter<AppVH>() {
        override fun getItemCount() = items.size

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): AppVH {
            val box = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
                setPadding(s(8), s(18), s(8), s(14))
            }
            box.layoutParams = RecyclerView.LayoutParams(MP, s(176)).apply { setMargins(s(8), s(8), s(8), s(8)) }
            focusable(box, 24)
            val img = ImageView(this@MainActivity)
            box.addView(img, LinearLayout.LayoutParams(s(92), s(92)))
            val label = tv("", 23, "#F1F3F5")
            label.gravity = Gravity.CENTER
            box.addView(label, lpTop(12))
            return AppVH(box, img, label)
        }

        override fun onBindViewHolder(h: AppVH, pos: Int) {
            val a = items[pos]
            h.img.setImageDrawable(a.icon)
            h.label.text = a.label
            h.box.setOnClickListener {
                try { startActivity(a.intent) } catch (e: Exception) { toast("Cannot open " + a.label) }
            }
            h.box.setOnLongClickListener {
                try {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + a.pkg)))
                } catch (e: Exception) { toast("App info not available") }
                true
            }
        }
    }

    // ---------------------------------------------------------------- MORE / settings

    private fun showMore() {
        val colm = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; clipChildren = false }
        colm.addView(tv("More", 56, "#FFFFFF", true))
        colm.addView(tv("Settings and information", 25, "#9AA0A6"), lpTop(8))
        fun item(t: String, v: String, a: () -> Unit) {
            val r = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(s(30), 0, s(30), 0)
            }
            r.addView(tv(t, 32, "#FFFFFF"), LinearLayout.LayoutParams(0, WC, 1f))
            r.addView(tv(v, 28, "#7FB0FF"), LinearLayout.LayoutParams(WC, WC))
            focusable(r, 22, false)
            r.setOnClickListener { a() }
            colm.addView(r, LinearLayout.LayoutParams(MP, s(92)).apply { topMargin = s(14) })
        }
        item("Sort files by", sortNames[sortMode]) { cycleSort() }
        item("Show hidden files", if (showHidden) "On" else "Off") { toggleHidden() }
        item("Storage permission", if (hasPerm()) "Granted" else "Press to request") { requestPerm() }
        item("All-files access (Android setting)", "Open") { openAllFiles() }
        item("About Horyn Files", "v1.0") { about() }
        setScreen("more", "more", colm) { showMore() }
    }

    private fun openAllFiles() {
        if (Build.VERSION.SDK_INT >= 30) {
            try {
                startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:" + packageName)))
            } catch (e: Exception) {
                try { startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION)) } catch (e2: Exception) { toast("Not available on this TV") }
            }
        } else toast("Not needed on this Android version")
    }

    private fun about() {
        AlertDialog.Builder(this)
            .setTitle("Horyn Files v1.0")
            .setMessage(
                "A fast, modern file manager for Android TV.\n\n" +
                "Shows every storage volume that Android has mounted: internal storage and USB drives " +
                "(FAT32, exFAT, ext4 and NTFS wherever your TV firmware supports it).\n\n" +
                "Tips: hold OK on a file for the menu \u2022 press MENU for folder options \u2022 BACK goes up one folder."
            )
            .setPositiveButton("OK", null)
            .show()
    }

    private fun cycleSort() {
        sortMode = (sortMode + 1) % 3
        prefs.edit().putInt("sort", sortMode).apply()
        reloader()
    }

    private fun toggleHidden() {
        showHidden = !showHidden
        prefs.edit().putBoolean("hidden", showHidden).apply()
        reloader()
    }

    // ---------------------------------------------------------------- file operations

    private fun mimeOf(f: File): String {
        val e = f.extension.lowercase(Locale.ROOT)
        val m = MimeTypeMap.getSingleton().getMimeTypeFromExtension(e)
        if (m != null) return m
        return when (typeOf(f)) {
            "video" -> "video/*"
            "image" -> "image/*"
            "audio" -> "audio/*"
            "apk" -> "application/vnd.android.package-archive"
            "doc" -> "text/plain"
            else -> "*/*"
        }
    }

    private fun openFile(f: File) {
        try {
            val uri = FileProvider.getUriForFile(this, packageName + ".fp", f)
            val i = Intent(Intent.ACTION_VIEW).setDataAndType(uri, mimeOf(f))
            i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            startActivity(i)
        } catch (e: Exception) {
            toast("No app found to open this file")
        }
    }

    private fun saveFavs() { prefs.edit().putStringSet("favs", HashSet(favs)).apply() }

    private fun showMenu(f: File) {
        val names = ArrayList<String>()
        val acts = ArrayList<() -> Unit>()
        fun opt(n: String, a: () -> Unit) { names.add(n); acts.add(a) }
        opt(if (f.isDirectory) "Open folder" else "Open") { if (f.isDirectory) showFolder(f) else openFile(f) }
        opt("Copy") { clip = f; clipCut = false; toast("Copied") }
        opt("Cut") { clip = f; clipCut = true; toast("Ready to move") }
        if (f.isDirectory && clip != null) opt("Paste into this folder") { paste(f) }
        opt("Rename") { renameFile(f) }
        opt("Delete") { confirmDelete(f) }
        if (favs.contains(f.path)) opt("Remove from Favorites") { favs.remove(f.path); saveFavs(); toast("Removed"); if (mode == "fav") reloader() }
        else opt("Add to Favorites") { favs.add(f.path); saveFavs(); toast("Added to Favorites") }
        opt("Properties") { props(f) }
        AlertDialog.Builder(this).setTitle(f.name)
            .setItems(names.toTypedArray()) { _, i -> acts[i]() }
            .show()
    }

    private fun folderMenu() {
        val names = ArrayList<String>()
        val acts = ArrayList<() -> Unit>()
        fun opt(n: String, a: () -> Unit) { names.add(n); acts.add(a) }
        opt("New folder") { newFolder() }
        if (clip != null) opt("Paste here") { pasteHere() }
        opt("Sort by: " + sortNames[sortMode]) { cycleSort() }
        opt(if (showHidden) "Hide hidden files" else "Show hidden files") { toggleHidden() }
        AlertDialog.Builder(this).setTitle("Folder options")
            .setItems(names.toTypedArray()) { _, i -> acts[i]() }
            .show()
    }

    private fun prompt(title: String, init: String, ok: (String) -> Unit) {
        val et = EditText(this).apply {
            setText(init)
            setSingleLine()
            setSelectAllOnFocus(true)
        }
        AlertDialog.Builder(this).setTitle(title).setView(et)
            .setPositiveButton("OK") { _, _ ->
                val t = et.text.toString().trim()
                if (t.isNotEmpty()) ok(t)
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    private fun newFolder() {
        val d = cur ?: return
        prompt("New folder", "New folder") { n ->
            val t = File(d, n)
            if (t.exists()) toast("Already exists") else if (t.mkdirs()) reloader() else toast("Could not create folder (read-only drive?)")
        }
    }

    private fun renameFile(f: File) {
        prompt("Rename", f.name) { n ->
            val t = File(f.parentFile, n)
            if (t.exists()) toast("Already exists") else if (f.renameTo(t)) reloader() else toast("Could not rename")
        }
    }

    private fun confirmDelete(f: File) {
        AlertDialog.Builder(this).setTitle("Delete \"" + f.name + "\"?")
            .setMessage("This cannot be undone.")
            .setPositiveButton("Delete") { _, _ ->
                io.execute {
                    val ok = try { f.deleteRecursively() } catch (e: Exception) { false }
                    ui.post {
                        toast(if (ok) "Deleted" else "Could not delete")
                        if (favs.remove(f.path)) saveFavs()
                        reloader()
                    }
                }
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    private fun uniqueDest(dir: File, name: String): File {
        var d = File(dir, name)
        if (!d.exists()) return d
        val base = if (name.contains('.')) name.substringBeforeLast('.') else name
        val ext = if (name.contains('.')) "." + name.substringAfterLast('.') else ""
        var i = 1
        d = File(dir, base + " (" + i + ")" + ext)
        while (d.exists()) {
            i++
            d = File(dir, base + " (" + i + ")" + ext)
        }
        return d
    }

    private fun pasteHere() {
        val d = cur
        if (d == null) { toast("Open a folder first"); return }
        paste(d)
    }

    private fun paste(dir: File) {
        val src = clip
        if (src == null) { toast("Nothing to paste"); return }
        if (src.isDirectory && dir.path.startsWith(src.path)) { toast("Cannot paste a folder into itself"); return }
        val cut = clipCut
        toast(if (cut) "Moving\u2026" else "Copying\u2026")
        io.execute {
            val ok = try {
                val dst = uniqueDest(dir, src.name)
                if (cut) {
                    if (!src.renameTo(dst)) {
                        src.copyRecursively(dst, false)
                        src.deleteRecursively()
                    }
                } else src.copyRecursively(dst, false)
                true
            } catch (e: Exception) { false }
            ui.post {
                toast(if (ok) "Done" else "Failed")
                if (cut && ok) clip = null
                reloader()
            }
        }
    }

    private fun props(f: File) {
        val head = "Path: " + f.path + "\nModified: " + dateFmt.format(Date(f.lastModified())) + "\n"
        val dlg = AlertDialog.Builder(this).setTitle(f.name)
            .setMessage(head + "Size: " + (if (f.isDirectory) "calculating\u2026" else fmt(f.length())))
            .setPositiveButton("OK", null).create()
        dlg.show()
        if (f.isDirectory) {
            io.execute {
                val t = try { f.walkTopDown().filter { it.isFile }.fold(0L) { a, x -> a + x.length() } } catch (e: Exception) { 0L }
                ui.post { if (dlg.isShowing) dlg.setMessage(head + "Size: " + fmt(t)) }
            }
        }
    }
}
HORYN_EOF
w 'app/src/main/java/com/horyn/files/Views.kt' <<'HORYN_EOF'
package com.horyn.files

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.Shader
import android.graphics.LinearGradient
import android.view.View
import androidx.core.graphics.PathParser

/** Material-style 24x24 icon paths, drawn by IconView (no image files needed). */
object P {
    const val HOME = "M10,20v-6h4v6h5v-8h3L12,3 2,12h3v8z"
    const val USB = "M15,7v4h1v2h-3V5h2l-3,-4 -3,4h2v8H8v-2.07c0.7,-0.37 1.2,-1.08 1.2,-1.93 0,-1.21 -0.99,-2.2 -2.2,-2.2 -1.21,0 -2.2,0.99 -2.2,2.2 0,0.85 0.5,1.56 1.2,1.93V13c0,1.11 0.89,2 2,2h3v3.05c-0.71,0.37 -1.2,1.1 -1.2,1.95 0,1.22 0.99,2.2 2.2,2.2 1.21,0 2.2,-0.98 2.2,-2.2 0,-0.85 -0.49,-1.58 -1.2,-1.95V15h3c1.11,0 2,-0.89 2,-2v-2h1V7h-4z"
    const val DOWNLOAD = "M19,9h-4V3H9v6H5l7,7 7,-7zM5,18v2h14v-2H5z"
    const val STAR = "M12,17.27L18.18,21l-1.64,-7.03L22,9.24l-7.19,-0.61L12,2 9.19,8.63 2,9.24l5.46,4.73L5.82,21z"
    const val PLAY = "M12,2C6.48,2 2,6.48 2,12s4.48,10 10,10 10,-4.48 10,-10S17.52,2 12,2zM10,16.5v-9l6,4.5 -6,4.5z"
    const val IMAGE = "M21,19V5c0,-1.1 -0.9,-2 -2,-2H5c-1.1,0 -2,0.9 -2,2v14c0,1.1 0.9,2 2,2h14c1.1,0 2,-0.9 2,-2zM8.5,13.5l2.5,3.01L14.5,12l4.5,6H5l3.5,-4.5z"
    const val APPS = "M4,8h4V4H4v4zM10,20h4v-4h-4v4zM4,20h4v-4H4v4zM4,14h4v-4H4v4zM10,14h4v-4h-4v4zM16,4v4h4V4h-4zM10,8h4V4h-4v4zM16,14h4v-4h-4v4zM16,20h4v-4h-4v4z"
    const val MUSIC = "M12,3v10.55c-0.59,-0.34 -1.27,-0.55 -2,-0.55 -2.21,0 -4,1.79 -4,4s1.79,4 4,4 4,-1.79 4,-4V7h4V3h-6z"
    const val DOC = "M14,2H6c-1.1,0 -1.99,0.9 -1.99,2L4,20c0,1.1 0.89,2 1.99,2H18c1.1,0 2,-0.9 2,-2V8l-6,-6zM16,18H8v-2h8v2zM16,14H8v-2h8v2zM13,9V3.5L18.5,9H13z"
    const val FILE = "M6,2c-1.1,0 -1.99,0.9 -1.99,2L4,20c0,1.1 0.89,2 1.99,2H18c1.1,0 2,-0.9 2,-2V8l-6,-6H6zM13,9V3.5L18.5,9H13z"
    const val FOLDER = "M10,4H4c-1.1,0 -1.99,0.9 -1.99,2L2,18c0,1.1 0.9,2 2,2h16c1.1,0 2,-0.9 2,-2V8c0,-1.1 -0.9,-2 -2,-2h-8l-2,-2z"
    const val MORE = "M6,10c-1.1,0 -2,0.9 -2,2s0.9,2 2,2 2,-0.9 2,-2 -0.9,-2 -2,-2zM18,10c-1.1,0 -2,0.9 -2,2s0.9,2 2,2 2,-0.9 2,-2 -0.9,-2 -2,-2zM12,10c-1.1,0 -2,0.9 -2,2s0.9,2 2,2 2,-0.9 2,-2 -0.9,-2 -2,-2z"
    const val SEARCH = "M15.5,14h-0.79l-0.28,-0.27C15.41,12.59 16,11.11 16,9.5 16,5.91 13.09,3 9.5,3S3,5.91 3,9.5 5.91,16 9.5,16c1.61,0 3.09,-0.59 4.23,-1.57l0.27,0.28v0.79l5,4.99L20.49,19l-4.99,-5zM9.5,14C7.01,14 5,11.99 5,9.5S7.01,5 9.5,5 14,7.01 14,9.5 11.99,14 9.5,14z"
    const val GEAR = "M19.14,12.94c0.04,-0.3 0.06,-0.61 0.06,-0.94 0,-0.32 -0.02,-0.64 -0.07,-0.94l2.03,-1.58c0.18,-0.14 0.23,-0.41 0.12,-0.61l-1.92,-3.32c-0.12,-0.22 -0.37,-0.29 -0.59,-0.22l-2.39,0.96c-0.5,-0.38 -1.03,-0.7 -1.62,-0.94L14.4,2.81c-0.04,-0.24 -0.24,-0.41 -0.48,-0.41h-3.84c-0.24,0 -0.43,0.17 -0.47,0.41L9.25,5.35C8.66,5.59 8.12,5.92 7.63,6.29L5.24,5.33c-0.22,-0.08 -0.47,0 -0.59,0.22L2.74,8.87C2.62,9.08 2.66,9.34 2.86,9.48l2.03,1.58C4.84,11.36 4.8,11.69 4.8,12s0.02,0.64 0.07,0.94l-2.03,1.58c-0.18,0.14 -0.23,0.41 -0.12,0.61l1.92,3.32c0.12,0.22 0.37,0.29 0.59,0.22l2.39,-0.96c0.5,0.38 1.03,0.7 1.62,0.94l0.36,2.54c0.05,0.24 0.24,0.41 0.48,0.41h3.84c0.24,0 0.44,-0.17 0.47,-0.41l0.36,-2.54c0.59,-0.24 1.13,-0.56 1.62,-0.94l2.39,0.96c0.22,0.08 0.47,0 0.59,-0.22l1.92,-3.32c0.12,-0.22 0.07,-0.47 -0.12,-0.61L19.14,12.94zM12,15.6c-1.98,0 -3.6,-1.62 -3.6,-3.6s1.62,-3.6 3.6,-3.6 3.6,1.62 3.6,3.6S13.98,15.6 12,15.6z"
    const val CHEV = "M10,6L8.59,7.41 13.17,12l-4.58,4.59L10,18l6,-6z"
    const val H = "M6.5,5h2.6v5.4h5.8V5h2.6v14h-2.6v-5.9H9.1V19H6.5z"
}

class IconView(c: Context, d: String, color: Int = Color.WHITE) : View(c) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var path: Path = parse(d)
    private var tint: Int = color

    private fun parse(d: String): Path = try {
        PathParser.createPathFromPathData(d)
    } catch (e: Exception) {
        Path().apply { addCircle(12f, 12f, 9f, Path.Direction.CW) }
    }

    fun set(d: String, color: Int) {
        path = parse(d)
        tint = color
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val aw = width - paddingLeft - paddingRight
        val ah = height - paddingTop - paddingBottom
        val sc = Math.min(aw, ah) / 24f
        canvas.save()
        canvas.translate(paddingLeft + (aw - 24 * sc) / 2f, paddingTop + (ah - 24 * sc) / 2f)
        canvas.scale(sc, sc)
        paint.color = tint
        canvas.drawPath(path, paint)
        canvas.restore()
    }
}

class BarView(c: Context, private val frac: Float, private val color: Int) : View(c) {
    private val p = Paint(Paint.ANTI_ALIAS_FLAG)
    override fun onDraw(cv: Canvas) {
        val h = height.toFloat()
        val r = h / 2f
        p.color = Color.parseColor("#33FFFFFF")
        cv.drawRoundRect(0f, 0f, width.toFloat(), h, r, r, p)
        p.color = color
        val w = Math.max(h, width * Math.min(1f, Math.max(0f, frac)))
        cv.drawRoundRect(0f, 0f, w, h, r, r, p)
    }
}

/** Dark, soft "wave" background like the reference design. */
class BgView(c: Context) : View(c) {
    private val p = Paint(Paint.ANTI_ALIAS_FLAG)
    override fun onDraw(cv: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        cv.drawColor(Color.parseColor("#08090B"))
        p.shader = RadialGradient(
            w * 0.78f, h * 0.05f, w * 0.7f,
            intArrayOf(Color.parseColor("#2A2D34"), Color.parseColor("#08090B")), null, Shader.TileMode.CLAMP
        )
        cv.drawRect(0f, 0f, w, h, p)

        val a = Path()
        a.moveTo(w * 0.42f, 0f)
        a.cubicTo(w * 0.40f, h * 0.14f, w * 0.30f, h * 0.24f, 0f, h * 0.27f)
        a.lineTo(0f, 0f)
        a.close()
        p.shader = LinearGradient(0f, 0f, w * 0.4f, h * 0.3f, Color.parseColor("#26FFFFFF"), Color.parseColor("#04FFFFFF"), Shader.TileMode.CLAMP)
        cv.drawPath(a, p)

        val b = Path()
        b.moveTo(w, h * 0.60f)
        b.cubicTo(w * 0.86f, h * 0.64f, w * 0.78f, h * 0.84f, w * 0.70f, h)
        b.lineTo(w, h)
        b.close()
        p.shader = LinearGradient(w, h * 0.6f, w * 0.7f, h, Color.parseColor("#22FFFFFF"), Color.parseColor("#03FFFFFF"), Shader.TileMode.CLAMP)
        cv.drawPath(b, p)

        val c2 = Path()
        c2.moveTo(w * 0.52f, 0f)
        c2.cubicTo(w * 0.50f, h * 0.10f, w * 0.40f, h * 0.20f, w * 0.18f, h * 0.24f)
        p.shader = null
        p.style = Paint.Style.STROKE
        p.strokeWidth = 2f
        p.color = Color.parseColor("#18FFFFFF")
        cv.drawPath(c2, p)
        p.style = Paint.Style.FILL
    }
}
HORYN_EOF
w 'app/src/main/res/drawable/banner.xml' <<'HORYN_EOF'
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="320dp" android:height="180dp" android:viewportWidth="320" android:viewportHeight="180">
    <path android:fillColor="#0E1014" android:pathData="M0,0h320v180h-320z" />
    <path android:fillColor="#2A2E36" android:pathData="M100,48h50l12,14h58a8,8 0 0 1 8,8v66a8,8 0 0 1 -8,8h-120a8,8 0 0 1 -8,-8v-80a8,8 0 0 1 8,-8z" />
    <path android:fillColor="#FFFFFF" android:pathData="M138,82h10v14h24v-14h10v44h-10v-18h-24v18h-10z" />
    <path android:fillColor="#4C8DFF" android:pathData="M92,152h136v4h-136z" />
</vector>
HORYN_EOF
w 'app/src/main/res/drawable/ic_launcher.xml' <<'HORYN_EOF'
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">
    <path android:fillColor="#0E1014" android:pathData="M0,0h108v108h-108z" />
    <path android:fillColor="#2A2E36" android:pathData="M24,32h22l6,8h32a4,4 0 0 1 4,4v36a4,4 0 0 1 -4,4h-60a4,4 0 0 1 -4,-4v-44a4,4 0 0 1 4,-4z" />
    <path android:fillColor="#FFFFFF" android:pathData="M38,50h6v8h20v-8h6v26h-6v-10h-20v10h-6z" />
    <path android:fillColor="#4C8DFF" android:pathData="M20,90h68v3h-68z" />
</vector>
HORYN_EOF
w 'app/src/main/res/values/strings.xml' <<'HORYN_EOF'
<resources>
    <string name="app_name">Horyn Files</string>
</resources>
HORYN_EOF
w 'app/src/main/res/values/themes.xml' <<'HORYN_EOF'
<resources>
    <style name="AppTheme" parent="android:Theme.Material.NoActionBar">
        <item name="android:windowBackground">@android:color/black</item>
        <item name="android:colorAccent">#4C8DFF</item>
    </style>
</resources>
HORYN_EOF
w 'app/src/main/res/xml/file_paths.xml' <<'HORYN_EOF'
<?xml version="1.0" encoding="utf-8"?>
<paths>
    <root-path name="root" path="." />
</paths>
HORYN_EOF
w 'build.gradle.kts' <<'HORYN_EOF'
plugins {
    id("com.android.application") version "8.5.2" apply false
    id("org.jetbrains.kotlin.android") version "1.9.24" apply false
}
HORYN_EOF
w 'gradle.properties' <<'HORYN_EOF'
org.gradle.jvmargs=-Xmx2048m -Dfile.encoding=UTF-8
org.gradle.parallel=true
android.useAndroidX=true
android.nonTransitiveRClass=true
kotlin.code.style=official
HORYN_EOF
w 'settings.gradle.kts' <<'HORYN_EOF'
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories { google(); mavenCentral() }
}
rootProject.name = "HorynFiles"
include(":app")
HORYN_EOF
echo "sdk.dir=$SDK" > "$PROJ/local.properties"
ok "Project written to $PROJ"

say "6/7  Creating your private signing key (kept for future updates)"
if [ ! -f "$KS" ]; then
  keytool -genkeypair -keystore "$KS" -alias horyn -keyalg RSA -keysize 2048 -validity 36500 \
    -storepass horynfiles -keypass horynfiles -dname "CN=Horyn Files, O=Horyn, C=IR" >/dev/null 2>&1
fi
ok "Key ready: $KS"

say "7/7  Building the APK (first build downloads dependencies, 3-8 minutes)"
cd "$PROJ"
"$GRADLE_HOME/bin/gradle" --console=plain --no-daemon assembleRelease -PksPath="$KS"
APK="$PROJ/app/build/outputs/apk/release/app-release.apk"
[ -f "$APK" ] || { echo "APK not found - build failed."; exit 1; }
cp "$APK" "$OUT_DIR/Horyn-Files.apk"

echo
printf '\033[1;32m=====================================================\033[0m\n'
printf '\033[1;32m  DONE!  Your TV app is ready:\033[0m\n'
printf '\033[1m  %s\033[0m\n' "$OUT_DIR/Horyn-Files.apk"
printf '\033[1;32m=====================================================\033[0m\n'
echo
echo "Install on the TV over Wi-Fi (ADB):"
echo "  TV: Settings > Device Preferences > About > tap 'Build' 7 times"
echo "  TV: Settings > Device Preferences > Developer options > enable 'USB/Network debugging'"
echo "  TV: Settings > Network & Internet > your Wi-Fi > note the IP address"
echo
TVIP=""
read -r -p "Enter the TV IP now to install automatically (or press Enter to skip): " TVIP </dev/tty || true
if [ -n "$TVIP" ]; then
  adb kill-server >/dev/null 2>&1 || true
  adb connect "$TVIP:5555"
  echo "-> Accept the 'Allow debugging' prompt on the TV if it appears, then wait..."
  sleep 4
  adb -s "$TVIP:5555" install -r "$OUT_DIR/Horyn-Files.apk" && ok "Installed! Open 'Horyn Files' on your TV." \
    || warn "ADB install failed. Copy the APK to a USB drive and install it from the TV instead."
else
  echo "Alternative: copy Horyn-Files.apk to a USB drive, plug it into the TV and open it"
  echo "with any file manager (allow 'Install unknown apps' when asked)."
fi

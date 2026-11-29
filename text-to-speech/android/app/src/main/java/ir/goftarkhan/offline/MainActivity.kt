package ir.goftarkhan.offline

import android.app.Activity
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import android.content.ContentValues
import android.provider.MediaStore
import android.os.Build
import java.io.File
import java.io.FileInputStream
import java.util.Locale
import java.util.UUID

class MainActivity : Activity(), TextToSpeech.OnInitListener {
    private lateinit var web: WebView
    private var tts: TextToSpeech? = null
    private var ready = false
    private var pendingText: String? = null
    private var pendingRate = 1.0f
    private var pendingPitch = 1.0f

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        tts = TextToSpeech(this, this)
        web = WebView(this)
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true
        web.webViewClient = WebViewClient()
        web.webChromeClient = WebChromeClient()
        web.addJavascriptInterface(Bridge(), "AndroidTTS")
        setContentView(web)
        web.loadUrl("file:///android_asset/index.html")
    }

    override fun onInit(status: Int) {
        if (status == TextToSpeech.SUCCESS) {
            val result = tts?.setLanguage(Locale("fa", "IR"))
            ready = result != null && result != TextToSpeech.LANG_MISSING_DATA &&
                    result != TextToSpeech.LANG_NOT_SUPPORTED
            if (ready && pendingText != null) {
                generateFile(pendingText!!, pendingRate, pendingPitch)
                pendingText = null
            }
            notifyPage(if (ready) "موتور فارسی آماده است." else
                "صدای فارسی روی گوشی نصب نیست یا پشتیبانی نمی‌شود. بسته صدای فارسی را در تنظیمات گفتار اندروید نصب کنید.")
        } else {
            notifyPage("موتور گفتار اندروید راه‌اندازی نشد.")
        }
    }

    private inner class Bridge {
        @JavascriptInterface fun isAvailable(): Boolean = true
        @JavascriptInterface fun generate(text: String, rate: Float, pitch: Float) {
            runOnUiThread {
                if (!ready) {
                    pendingText = text
                    pendingRate = rate.coerceIn(0.5f, 2f)
                    pendingPitch = pitch.coerceIn(0.5f, 2f)
                    notifyPage("در انتظار آماده شدن موتور گفتار...")
                } else generateFile(text, rate, pitch)
            }
        }
    }

    private fun generateFile(text: String, rate: Float, pitch: Float) {
        val engine = tts ?: return
        if (text.isBlank()) { notifyPage("ابتدا متن وارد کنید."); return }
        engine.setLanguage(Locale("fa", "IR"))
        engine.setSpeechRate(rate.coerceIn(0.5f, 2f))
        engine.setPitch(pitch.coerceIn(0.5f, 2f))
        val temp = File(cacheDir, "speech_${UUID.randomUUID()}.wav")
        val id = temp.name
        engine.setOnUtteranceProgressListener(object : android.speech.tts.UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {}
            override fun onError(utteranceId: String?) {
                runOnUiThread { notifyPage("ساخت فایل صوتی ناموفق بود؛ صدای فارسی آفلاین را بررسی کنید.") }
            }
            override fun onDone(utteranceId: String?) {
                if (utteranceId != id || !temp.exists()) return
                try {
                    val name = "GoftarKhan_${System.currentTimeMillis()}.wav"
                    if (Build.VERSION.SDK_INT >= 29) {
                        val values = ContentValues().apply {
                            put(MediaStore.Downloads.DISPLAY_NAME, name)
                            put(MediaStore.Downloads.MIME_TYPE, "audio/wav")
                            put(MediaStore.Downloads.RELATIVE_PATH, "Download/GoftarKhan")
                        }
                        val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                            ?: throw Exception("ذخیره‌ساز فایل در دسترس نیست")
                        contentResolver.openOutputStream(uri).use { output ->
                            FileInputStream(temp).use { input -> input.copyTo(output!!) }
                        }
                    } else {
                        val dir = getExternalFilesDir(android.os.Environment.DIRECTORY_DOWNLOADS) ?: filesDir
                        temp.copyTo(File(dir, name), overwrite = true)
                    }
                    temp.delete()
                    runOnUiThread { notifyPage("فایل صوتی در پوشه Downloads/GoftarKhan ذخیره شد.", true) }
                } catch (e: Exception) {
                    runOnUiThread { notifyPage("ذخیره فایل ناموفق بود: ${e.message}") }
                }
            }
        })
        val result = engine.synthesizeToFile(text, Bundle(), temp, id)
        if (result != TextToSpeech.SUCCESS) notifyPage("موتور گفتار نتوانست ساخت فایل را آغاز کند.")
        else notifyPage("در حال ساخت فایل صوتی آفلاین...")
    }

    private fun notifyPage(message: String, success: Boolean = false) {
        if (::web.isInitialized) {
            val safe = org.json.JSONObject.quote(message)
            web.post { web.evaluateJavascript("window.nativeTTSResult && window.nativeTTSResult($safe, $success);", null) }
        }
    }

    override fun onDestroy() {
        tts?.stop()
        tts?.shutdown()
        super.onDestroy()
    }
}

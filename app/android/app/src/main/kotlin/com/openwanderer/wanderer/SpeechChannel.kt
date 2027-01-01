package com.openwanderer.wanderer

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.MissingResourceException
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * The voice for the turn instructions, see speech_engine.dart. Only voices that
 * need no network are used, and other audio is lowered while one speaks.
 *
 * Looking for a voice takes noticeable time, so everything happens on a thread
 * of its own. All fields belong to that thread.
 */
class SpeechChannel(private val context: Context, messenger: BinaryMessenger) {
    private class Sentence(val id: String, private var reply: ((Boolean) -> Unit)?) {
        fun answer(started: Boolean) {
            reply?.invoke(started)
            reply = null
        }
    }

    private val channel = MethodChannel(messenger, CHANNEL)
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private val audioManager =
        context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()
    private val focus =
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(attributes)
            .build()

    private var tts: TextToSpeech? = null
    private var ready = false

    /** Calls that wait for the engine to load. */
    private val waiting = mutableListOf<(TextToSpeech?) -> Unit>()
    private val found = mutableMapOf<List<String>, Voice>()

    /** The sentence being said, or about to be. */
    private var sentence: Sentence? = null
    private var count = 0

    private val listener = object : UtteranceProgressListener() {
        override fun onStart(utteranceId: String?) = post {
            sentence?.takeIf { it.id == utteranceId }?.answer(true)
        }

        override fun onDone(utteranceId: String?) = post { finished(utteranceId) }

        override fun onStop(utteranceId: String?, interrupted: Boolean) =
            post { finished(utteranceId) }

        @Deprecated("Deprecated in Java")
        override fun onError(utteranceId: String?) = post { finished(utteranceId) }

        override fun onError(utteranceId: String?, errorCode: Int) =
            post { finished(utteranceId) }
    }

    init {
        channel.setMethodCallHandler(::handle)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        post { release() }
        worker.shutdown()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val reply = { value: Any? -> main.post { result.success(value) }; Unit }
        val tags = call.argument<List<String>>("tags").orEmpty()
        when (call.method) {
            "prepare" -> post {
                withEngine { engine ->
                    reply(engine != null && findVoice(engine, tags) != null)
                }
            }
            "speak" -> {
                val text = call.argument<String>("text").orEmpty()
                val ifQuiet = call.argument<Boolean>("ifQuiet") ?: false
                post {
                    if (ifQuiet && sentence != null) reply(false)
                    else speak(text, tags, reply)
                }
            }
            "stop" -> post {
                silence()
                reply(null)
            }
            "release" -> post {
                release()
                reply(null)
            }
            else -> result.notImplemented()
        }
    }

    /** A callback of the engine can arrive after [dispose]. */
    private fun post(block: () -> Unit) {
        try {
            worker.execute(block)
        } catch (_: RejectedExecutionException) {
        }
    }

    /**
     * Runs [action] with the loaded engine, or with null if it cannot be
     * loaded. The engine is created when first needed: most users never need it.
     */
    private fun withEngine(action: (TextToSpeech?) -> Unit) {
        val engine = tts
        if (engine != null && ready) {
            action(engine)
            return
        }
        waiting.add(action)
        if (engine != null) return

        var created: TextToSpeech? = null
        // Posted, because this can fire before the constructor has returned.
        created = TextToSpeech(context) { status -> post { onInit(created, status) } }
        tts = created
    }

    private fun onInit(engine: TextToSpeech?, status: Int) {
        // Released meanwhile.
        if (engine == null || engine !== tts) return
        if (status == TextToSpeech.SUCCESS) {
            ready = true
            engine.setOnUtteranceProgressListener(listener)
            runWaiting(engine)
        } else {
            // The next call tries again.
            tts = null
            engine.shutdown()
            runWaiting(null)
        }
    }

    private fun runWaiting(engine: TextToSpeech?) {
        val actions = waiting.toList()
        waiting.clear()
        actions.forEach { it(engine) }
    }

    private fun speak(text: String, tags: List<String>, reply: (Boolean) -> Unit) {
        val next = Sentence("speech-${++count}", reply)
        sentence?.answer(false)
        sentence = next
        withEngine { engine ->
            // Replaced or stopped while waiting, and answered then.
            if (sentence !== next) return@withEngine
            val started = engine != null && start(engine, tags, text, next.id)
            // Also silences the sentence this one was to replace.
            if (!started) silence()
        }
    }

    private fun start(
        engine: TextToSpeech,
        tags: List<String>,
        text: String,
        id: String,
    ): Boolean {
        // Never with whatever voice is set: it may speak another language.
        val voice = findVoice(engine, tags) ?: return false
        if (engine.setVoice(voice) != TextToSpeech.SUCCESS) return false
        engine.setAudioAttributes(attributes)
        // Refused during a phone call, among others.
        val granted = audioManager.requestAudioFocus(focus)
        if (granted != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        return engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, id) ==
            TextToSpeech.SUCCESS
    }

    /** The end of a replaced sentence must not take the focus from the next. */
    private fun finished(id: String?) {
        val current = sentence ?: return
        if (current.id != id) return
        current.answer(false)
        sentence = null
        audioManager.abandonAudioFocusRequest(focus)
    }

    private fun silence() {
        sentence?.answer(false)
        sentence = null
        if (ready) tts?.stop()
        audioManager.abandonAudioFocusRequest(focus)
    }

    private fun release() {
        silence()
        tts?.shutdown()
        tts = null
        ready = false
        // Voices can be installed or removed until the next time.
        found.clear()
        runWaiting(null)
    }

    private fun findVoice(engine: TextToSpeech, tags: List<String>): Voice? {
        found[tags]?.let { return it }
        for (tag in tags) {
            val wanted = Locale.forLanguageTag(tag)
            val own = if (engine.setLanguage(wanted) >= TextToSpeech.LANG_AVAILABLE) {
                engine.voice
            } else {
                null
            }
            val voice = own?.takeIf { usable(it, wanted) } ?: bestVoice(engine, wanted)
            if (voice != null) {
                found[tags] = voice
                return voice
            }
        }
        return null
    }

    private fun bestVoice(engine: TextToSpeech, wanted: Locale): Voice? {
        // Some engines return null or throw.
        val voices = runCatching { engine.voices }.getOrNull() ?: return null
        return voices.filter { usable(it, wanted) }.maxWithOrNull(
            compareBy(
                { it.locale.country == wanted.country },
                { it.quality },
                { -it.latency },
            ),
        )
    }

    private fun usable(voice: Voice, wanted: Locale): Boolean =
        !voice.isNetworkConnectionRequired &&
            voice.features?.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED) != true &&
            language(voice.locale) == language(wanted)

    /** Some engines report three-letter codes. */
    private fun language(locale: Locale): String {
        val code = try {
            locale.isO3Language
        } catch (_: MissingResourceException) {
            locale.language
        }
        // Norwegian Bokmål and Norwegian.
        return if (code == "nob") "nor" else code
    }

    companion object {
        private const val CHANNEL = "com.openwanderer.wanderer/speech"
    }
}

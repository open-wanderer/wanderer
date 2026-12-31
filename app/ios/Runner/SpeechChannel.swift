import AVFoundation
import Flutter

/// The voice for the turn instructions, see speech_engine.dart. Other audio is
/// lowered while it speaks.
///
/// Looking for a voice takes noticeable time, so everything happens on a queue
/// of its own. All properties belong to that queue.
final class SpeechChannel: NSObject, AVSpeechSynthesizerDelegate {
  private let channel: FlutterMethodChannel
  private let queue = DispatchQueue(label: "com.openwanderer.wanderer.speech")

  /// Set while a sentence is being said. A new one for every sentence: one that
  /// was stopped is reported not to speak again, and the callbacks of a
  /// replaced sentence can be told apart this way.
  private var synthesizer: AVSpeechSynthesizer?

  /// The answer still owed for the sentence.
  private var reply: FlutterResult?

  private var voices: [[String]: AVSpeechSynthesisVoice] = [:]

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.openwanderer.wanderer/speech", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.queue.async { self?.handle(call, result: result) }
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any]
    let tags = arguments?["tags"] as? [String] ?? []
    switch call.method {
    case "prepare":
      send(result, voice(for: tags) != nil)
    case "speak":
      if arguments?["ifQuiet"] as? Bool == true, synthesizer != nil {
        send(result, false)
        return
      }
      speak(arguments?["text"] as? String ?? "", tags: tags, result: result)
    case "stop":
      silence()
      send(result, nil)
    case "release":
      silence()
      voices = [:]
      send(result, nil)
    default:
      DispatchQueue.main.async { result(FlutterMethodNotImplemented) }
    }
  }

  private func speak(_ text: String, tags: [String], result: @escaping FlutterResult) {
    answer(false)
    // The session stays active while one sentence replaces another.
    let wasSpeaking = synthesizer != nil
    synthesizer?.stopSpeaking(at: .immediate)
    synthesizer = nil

    // Without a voice an utterance would use the phone's default one, which may
    // speak another language.
    guard !text.isEmpty, let voice = voice(for: tags), activate() else {
      if wasSpeaking { deactivate() }
      send(result, false)
      return
    }

    let next = AVSpeechSynthesizer()
    next.delegate = self
    synthesizer = next
    reply = result
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = voice
    next.speak(utterance)
  }

  private func silence() {
    answer(false)
    guard let current = synthesizer else { return }
    current.stopSpeaking(at: .immediate)
    synthesizer = nil
    deactivate()
  }

  private func activate() -> Bool {
    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(
        .playback, mode: .voicePrompt,
        options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
      // Fails during a phone call, among others.
      try session.setActive(true)
      return true
    } catch {
      return false
    }
  }

  private func deactivate() {
    // Fails if the audio has not wound down yet, and deactivates all the same.
    try? AVAudioSession.sharedInstance().setActive(
      false, options: .notifyOthersOnDeactivation)
  }

  private func voice(for tags: [String]) -> AVSpeechSynthesisVoice? {
    if let voice = voices[tags] { return voice }
    for tag in tags {
      if let voice = AVSpeechSynthesisVoice(language: tag),
        language(voice.language) == language(tag)
      {
        voices[tags] = voice
        return voice
      }
    }
    return nil
  }

  /// The language part of a tag, Norwegian under one name.
  private func language(_ tag: String) -> String {
    let code = tag.split(separator: "-").first.map { $0.lowercased() } ?? ""
    return code == "no" ? "nb" : code
  }

  private func answer(_ started: Bool) {
    guard let result = reply else { return }
    reply = nil
    send(result, started)
  }

  private func send(_ result: @escaping FlutterResult, _ value: Any?) {
    DispatchQueue.main.async { result(value) }
  }

  private func finished(_ finished: AVSpeechSynthesizer) {
    queue.async {
      guard finished === self.synthesizer else { return }
      self.answer(false)
      self.synthesizer = nil
      self.deactivate()
    }
  }

  func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance
  ) {
    queue.async {
      if synthesizer === self.synthesizer { self.answer(true) }
    }
  }

  func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
  ) {
    finished(synthesizer)
  }

  func speechSynthesizer(
    _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
  ) {
    finished(synthesizer)
  }
}

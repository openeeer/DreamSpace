import Flutter
import UIKit
import UserNotifications
import CoreHaptics

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var presentations: DreamPresentations?
  private var launchHaptics: DreamLaunchHaptics?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DreamSpaceNativeTabs") {
      registrar.register(DreamTabFactory(messenger: registrar.messenger()),
                         withId: "dreamspace/native-tabs")
      registrar.register(DreamGlassFactory(messenger: registrar.messenger()),
                         withId: "dreamspace/native-glass")
      presentations = DreamPresentations(messenger: registrar.messenger())
      launchHaptics = DreamLaunchHaptics(messenger: registrar.messenger())
    }
  }
}

/// Expressive, audio-free Core Haptics choreography synchronized with the launch
/// timeline. Uses two independent players (continuous wave + full-strength accents)
/// so the wave's dynamic intensity curve never attenuates or mutes transient hits.
final class DreamLaunchHaptics: NSObject {
  private let channel: FlutterMethodChannel
  private var engine: CHHapticEngine?
  private var swellPlayer: CHHapticPatternPlayer?
  private var accentPlayer: CHHapticPatternPlayer?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "dreamspace/launch-haptics", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(false); return }
      switch call.method {
      case "prepare": result(self.prepare())
      case "play":
        let options = call.arguments as? [String: Any] ?? [:]
        self.play(duration: (options["duration"] as? NSNumber)?.doubleValue ?? 1.75,
                   reduced: options["reducedMotion"] as? Bool ?? false)
        result(nil)
      case "stop": self.stop(); result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
    NotificationCenter.default.addObserver(self, selector: #selector(backgrounded),
      name: UIApplication.willResignActiveNotification, object: nil)
  }

  private func prepare() -> Bool {
    guard CHHapticEngine.capabilitiesForHardware().supportsHaptics,
          UIApplication.shared.applicationState != .background else { return false }
    do {
      if engine == nil {
        let next = try CHHapticEngine()
        next.playsHapticsOnly = true
        next.isAutoShutdownEnabled = true
        next.resetHandler = { [weak self] in
          DispatchQueue.main.async {
            self?.swellPlayer = nil
            self?.accentPlayer = nil
            self?.engine = nil
          }
        }
        engine = next
      }
      try engine?.start()
      return true
    } catch { stop(); return false }
  }

  /// Two-layer Taptic Engine choreography synchronized with the crescent fill,
  /// twin comets, meteors, and climax shockwave.
  private func play(duration requested: Double, reduced: Bool) {
    guard requested.isFinite,
          UIApplication.shared.applicationState != .background else { return }
    if engine == nil, !prepare() { return }
    let duration = min(2.2, max(1, requested))
    func tap(_ time: Double, _ intensity: Float, sharpness: Float = 0.50) -> CHHapticEvent {
      CHHapticEvent(eventType: .hapticTransient, parameters: [
        CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
      ], relativeTime: time)
    }

    do {
      try engine?.start()
      try? swellPlayer?.stop(atTime: CHHapticTimeImmediate)
      try? accentPlayer?.stop(atTime: CHHapticTimeImmediate)
      swellPlayer = nil
      accentPlayer = nil

      if !reduced {
        // Layer 1: Continuous rising liquid moonlight wave (0.06..0.79) on its
        // own player so its intensity curve never damps the transient pulses.
        let swellStart = duration * 0.06
        let swellSpan = duration * 0.73
        let swellEvents = [
          CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.38)
          ], relativeTime: swellStart, duration: swellSpan)
        ]
        let swellCurves = [
          CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
            .init(relativeTime: 0, value: 0.30),
            .init(relativeTime: swellSpan * 0.18, value: 0.68),
            .init(relativeTime: swellSpan * 0.36, value: 0.52),
            .init(relativeTime: swellSpan * 0.56, value: 0.84),
            .init(relativeTime: swellSpan * 0.74, value: 0.72),
            .init(relativeTime: swellSpan * 0.92, value: 1.0),
            .init(relativeTime: swellSpan, value: 0.0)
          ], relativeTime: swellStart),
          CHHapticParameterCurve(parameterID: .hapticSharpnessControl, controlPoints: [
            .init(relativeTime: 0, value: -0.05),
            .init(relativeTime: swellSpan * 0.45, value: 0.18),
            .init(relativeTime: swellSpan * 0.78, value: 0.35),
            .init(relativeTime: swellSpan * 0.94, value: 0.55),
            .init(relativeTime: swellSpan, value: 0.0)
          ], relativeTime: swellStart)
        ]
        let swellPattern = try CHHapticPattern(events: swellEvents, parameterCurves: swellCurves)
        swellPlayer = try engine?.makePlayer(with: swellPattern)
        try swellPlayer?.start(atTime: CHHapticTimeImmediate)

        // Layer 2: Unattenuated full-power rhythmic pulses + resonant climax
        // burst synced to orbit ignition, meteors, crescent completion (0.82),
        // horn star flash (0.89), and portal reveal (0.96).
        let accentEvents: [CHHapticEvent] = [
          tap(duration * 0.03, 0.72, sharpness: 0.58),
          tap(duration * 0.11, 0.78, sharpness: 0.44),
          tap(duration * 0.24, 0.68, sharpness: 0.62),
          tap(duration * 0.38, 0.76, sharpness: 0.52),
          tap(duration * 0.50, 0.88, sharpness: 0.64),
          tap(duration * 0.57, 0.60, sharpness: 0.45),
          tap(duration * 0.68, 0.92, sharpness: 0.72),
          tap(duration * 0.76, 0.84, sharpness: 0.78),
          CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.95),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.70)
          ], relativeTime: duration * 0.81, duration: min(0.14, duration * 0.08)),
          tap(duration * 0.82, 1.0, sharpness: 0.88),
          tap(duration * 0.89, 0.76, sharpness: 0.92),
          tap(duration * 0.96, 0.62, sharpness: 0.48)
        ]
        let accentPattern = try CHHapticPattern(events: accentEvents, parameterCurves: [])
        accentPlayer = try engine?.makePlayer(with: accentPattern)
        try accentPlayer?.start(atTime: CHHapticTimeImmediate)
      } else {
        // Reduce Motion keeps crisp milestones without the continuous wave.
        let reducedEvents: [CHHapticEvent] = [
          tap(duration * 0.08, 0.55, sharpness: 0.45),
          tap(duration * 0.48, 0.70, sharpness: 0.54),
          tap(duration * 0.82, 0.92, sharpness: 0.65),
          tap(duration * 0.95, 0.50, sharpness: 0.42)
        ]
        let pattern = try CHHapticPattern(events: reducedEvents, parameterCurves: [])
        accentPlayer = try engine?.makePlayer(with: pattern)
        try accentPlayer?.start(atTime: CHHapticTimeImmediate)
      }
    } catch { stop() }
  }

  private func stop() {
    try? swellPlayer?.stop(atTime: CHHapticTimeImmediate)
    try? accentPlayer?.stop(atTime: CHHapticTimeImmediate)
    swellPlayer = nil
    accentPlayer = nil
    engine?.stop(completionHandler: nil)
    engine = nil
  }
  @objc private func backgrounded() { stop() }
  deinit {
    NotificationCenter.default.removeObserver(self)
    stop()
    channel.setMethodCallHandler(nil)
  }
}
/// System modal presentation keeps menus, alerts and pickers in UIKit's material
/// hierarchy instead of drawing a Cupertino-shaped Flutter overlay.
final class DreamPresentations {
  private let channel: FlutterMethodChannel
  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "dreamspace/presentation", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.present(call, result: result)
    }
  }
  private func present(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let config = call.arguments as? [String: Any],
          let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows }).first(where: { $0.isKeyWindow }),
          var presenter = window.rootViewController else {
      result(FlutterError(code: "no_presenter", message: "No active window", details: nil))
      return
    }
    while let presented = presenter.presentedViewController { presenter = presented }
    let style: UIUserInterfaceStyle = (config["dark"] as? Bool ?? true) ? .dark : .light
    let title = config["title"] as? String
    let message = config["message"] as? String
    if call.method == "date" {
      let picker = DreamDateController(configuration: config, result: result)
      let navigation = UINavigationController(rootViewController: picker)
      navigation.overrideUserInterfaceStyle = style
      navigation.modalPresentationStyle = .pageSheet
      if #available(iOS 15.0, *), let sheet = navigation.sheetPresentationController {
        sheet.detents = [.medium()]
        sheet.prefersGrabberVisible = true
      }
      presenter.present(navigation, animated: !UIAccessibility.isReduceMotionEnabled)
      navigation.presentationController?.delegate = picker
      return
    }
    if call.method == "filters" {
      let filters = DreamFiltersController(configuration: config, result: result)
      let navigation = UINavigationController(rootViewController: filters)
      navigation.overrideUserInterfaceStyle = style
      navigation.modalPresentationStyle = .pageSheet
      if #available(iOS 15.0, *), let sheet = navigation.sheetPresentationController {
        sheet.detents = [.medium(), .large()]
        sheet.prefersGrabberVisible = true
      }
      presenter.present(navigation, animated: !UIAccessibility.isReduceMotionEnabled)
      navigation.presentationController?.delegate = filters
      return
    }
    let sheet = call.method == "actions"
    let alert = UIAlertController(title: title, message: message, preferredStyle: sheet ? .actionSheet : .alert)
    alert.overrideUserInterfaceStyle = style
    var completed = false
    let complete: (Any?) -> Void = { [weak alert] value in
      guard !completed else { return }
      completed = true
      guard let alert = alert else { result(value); return }
      alert.dismiss(animated: !UIAccessibility.isReduceMotionEnabled) { result(value) }
    }
    switch call.method {
    case "actions":
      for action in config["actions"] as? [[String: Any]] ?? [] {
        alert.addAction(UIAlertAction(title: action["label"] as? String,
          style: (action["destructive"] as? Bool ?? false) ? .destructive : .default) { _ in
          complete(action["id"] as? String)
        })
      }
      alert.addAction(UIAlertAction(title: config["cancel"] as? String, style: .cancel) { _ in complete(nil) })
    case "confirm":
      alert.addAction(UIAlertAction(title: config["cancel"] as? String, style: .cancel) { _ in complete(false) })
      alert.addAction(UIAlertAction(title: config["accept"] as? String, style: .destructive) { _ in complete(true) })
    case "prompt":
      alert.addTextField { field in
        field.text = config["value"] as? String
        field.autocapitalizationType = .sentences
        field.clearButtonMode = .whileEditing
      }
      alert.addAction(UIAlertAction(title: config["cancel"] as? String, style: .cancel) { _ in complete(nil) })
      alert.addAction(UIAlertAction(title: config["accept"] as? String, style: .default) { [weak alert] _ in
        complete(alert?.textFields?.first?.text)
      })
    case "alert":
      alert.addAction(UIAlertAction(title: config["close"] as? String, style: .default) { _ in complete(nil) })
    default:
      result(FlutterMethodNotImplemented)
      return
    }
    // Action sheets on iPad need an anchor; use the bottom center of the active view.
    if let popover = alert.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 60, width: 1, height: 1)
    }
    presenter.present(alert, animated: !UIAccessibility.isReduceMotionEnabled)
  }
}

class DreamSheetController: UIViewController, UIAdaptivePresentationControllerDelegate {
  let configuration: [String: Any]
  private var completion: FlutterResult?
  var english: Bool { configuration["language"] as? String == "en" }
  init(configuration: [String: Any], result: @escaping FlutterResult) {
    self.configuration = configuration
    completion = result
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    navigationItem.leftBarButtonItem = UIBarButtonItem(title: english ? "Cancel" : "Отмена", style: .plain,
      target: self, action: #selector(cancel))
    navigationItem.rightBarButtonItem = UIBarButtonItem(title: english ? "Done" : "Готово", style: .done,
      target: self, action: #selector(done))
  }
  func finish(_ value: Any?) {
    guard let complete = completion else { return }
    completion = nil
    // Return only after dismissing so Flutter may immediately push a route or share.
    dismiss(animated: !UIAccessibility.isReduceMotionEnabled) { complete(value) }
  }
  @objc func cancel() { finish(nil) }
  @objc func done() { finish(nil) }
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    completion?(nil)
    completion = nil
  }
}

final class DreamDateController: DreamSheetController {
  private let picker = UIDatePicker()
  override func viewDidLoad() {
    super.viewDidLoad()
    let mode = configuration["mode"] as? String ?? "dateAndTime"
    title = mode == "time" ? (english ? "Reminder time" : "Время напоминания") : (english ? "Dream date" : "Дата сна")
    picker.datePickerMode = mode == "time" ? .time : mode == "date" ? .date : .dateAndTime
    if #available(iOS 13.4, *) { picker.preferredDatePickerStyle = .wheels }
    picker.locale = Locale(identifier: english ? "en_GB" : "ru_RU")
    if let milliseconds = configuration["initial"] as? NSNumber {
      picker.date = Date(timeIntervalSince1970: milliseconds.doubleValue / 1000)
    }
    if mode != "time" { picker.minimumDate = Calendar.current.date(from: DateComponents(year: 1900, month: 1, day: 1)) }
    if let maximum = configuration["maximum"] as? NSNumber {
      picker.maximumDate = Date(timeIntervalSince1970: maximum.doubleValue / 1000)
    }
    picker.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(picker)
    NSLayoutConstraint.activate([
      picker.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
      picker.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
      picker.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor)
    ])
  }
  @objc override func done() { finish(Int64(picker.date.timeIntervalSince1970 * 1000)) }
}

final class DreamFiltersController: DreamSheetController {
  private let sort = UISegmentedControl()
  private let moods = UIPickerView()
  private let categories = UIPickerView()
  private var moodLabels: [String] = []
  private var categoryLabels: [String] = []
  override func viewDidLoad() {
    super.viewDidLoad()
    title = english ? "Journal options" : "Параметры дневника"
    moodLabels = configuration["moods"] as? [String] ?? []
    categoryLabels = configuration["categories"] as? [String] ?? []
    let sortTitles: [String] = english
      ? ["Newest first", "Oldest first"]
      : ["Сначала новые", "Сначала старые"]
    for index in sortTitles.indices {
      sort.insertSegment(withTitle: sortTitles[index], at: index, animated: false)
    }
    sort.selectedSegmentIndex = (configuration["oldest"] as? Bool ?? false) ? 1 : 0
    for picker in [moods, categories] { picker.dataSource = self; picker.delegate = self }
    moods.selectRow(configuration["moodIndex"] as? Int ?? 0, inComponent: 0, animated: false)
    categories.selectRow(configuration["categoryIndex"] as? Int ?? 0, inComponent: 0, animated: false)
    let stack = UIStackView()
    stack.axis = .vertical
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    let scroll = UIScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(scroll)
    scroll.addSubview(stack)
    func label(_ title: String) -> UILabel {
      let label = UILabel()
      label.text = title
      label.font = .preferredFont(forTextStyle: .headline)
      label.adjustsFontForContentSizeCategory = true
      return label
    }
    let reset = UIButton(type: .system)
    reset.setTitle(english ? "Reset filters" : "Сбросить фильтры", for: .normal)
    reset.addTarget(self, action: #selector(resetFilters), for: .touchUpInside)
    let controls: [UIView] = [label(english ? "Sort by date" : "Порядок записей"), sort,
                  label(english ? "Mood" : "Настроение"), moods,
                  label(english ? "Category" : "Категория"), categories, reset]
    for child in controls {
      stack.addArrangedSubview(child)
    }
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
      stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
      stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
      stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40),
      sort.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
      moods.heightAnchor.constraint(equalToConstant: max(130, UIFont.preferredFont(forTextStyle: .body).lineHeight * 6)),
      categories.heightAnchor.constraint(equalToConstant: max(130, UIFont.preferredFont(forTextStyle: .body).lineHeight * 6)),
      reset.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
    ])
  }
  @objc private func resetFilters() {
    sort.selectedSegmentIndex = 0
    moods.selectRow(0, inComponent: 0, animated: !UIAccessibility.isReduceMotionEnabled)
    categories.selectRow(0, inComponent: 0, animated: !UIAccessibility.isReduceMotionEnabled)
  }
  @objc override func done() {
    finish(["oldest": sort.selectedSegmentIndex == 1,
            "moodIndex": moods.selectedRow(inComponent: 0),
            "categoryIndex": categories.selectedRow(inComponent: 0)])
  }
}

extension DreamFiltersController: UIPickerViewDataSource, UIPickerViewDelegate {
  func numberOfComponents(in pickerView: UIPickerView) -> Int { 1 }
  func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
    pickerView === moods ? moodLabels.count : categoryLabels.count
  }
  func pickerView(_ pickerView: UIPickerView, viewForRow row: Int, forComponent component: Int, reusing view: UIView?) -> UIView {
    let label = (view as? UILabel) ?? UILabel()
    label.text = (pickerView === moods ? moodLabels : categoryLabels)[row]
    label.textAlignment = .center
    label.numberOfLines = 0
    label.font = .preferredFont(forTextStyle: .body)
    label.adjustsFontForContentSizeCategory = true
    return label
  }
  func pickerView(_ pickerView: UIPickerView, rowHeightForComponent component: Int) -> CGFloat {
    max(44, UIFont.preferredFont(forTextStyle: .body).lineHeight * 2)
  }
}

// These types stay in Runner's existing Sources entry so both CI providers build them.
final class DreamTabFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger
  init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64,
              arguments args: Any?) -> FlutterPlatformView {
    DreamNativeTabs(frame: frame, id: viewId, messenger: messenger,
                    configuration: args as? [String: Any] ?? [:])
  }
}

/// A real tab bar owns the selection lens, SF Symbols, accessibility and gestures.
/// Do not wrap it in a second glass effect or clip its system-drawn floating shape.
final class DreamTabHost: UIView {
  let bar = UITabBar()
  var heightChanged: ((CGFloat) -> Void)?
  private var reportedHeight: CGFloat = 0

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = .clear
    clipsToBounds = false
    addSubview(bar)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func layoutSubviews() {
    super.layoutSubviews()
    // Ask UIKit for its own height, including the home indicator and compact
    // landscape metrics, rather than forcing a cropped 76-point capsule.
    bar.frame = bounds
    bar.layoutIfNeeded()
    let height = bar.sizeThatFits(bounds.size).height
    bar.frame = CGRect(x: 0, y: bounds.height - height, width: bounds.width, height: height)
    if height > 0 && abs(height - reportedHeight) > 0.5 {
      reportedHeight = height
      heightChanged?(height)
    }
  }
  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    setNeedsLayout()
  }
}

final class DreamNativeTabs: NSObject, FlutterPlatformView, UITabBarDelegate {
  private let root: DreamTabHost
  private var bar: UITabBar { root.bar }
  private let channel: FlutterMethodChannel
  private var configuration: [String: Any] = [:]
  private var labels: [String] = []
  private var lastOpaque: Bool?

  init(frame: CGRect, id: Int64, messenger: FlutterBinaryMessenger,
       configuration: [String: Any]) {
    root = DreamTabHost(frame: frame)
    channel = FlutterMethodChannel(name: "dreamspace/native-tabs/\(id)",
                                   binaryMessenger: messenger)
    super.init()
    root.heightChanged = { [weak self] height in
      self?.channel.invokeMethod("height", arguments: Double(height))
    }
    bar.delegate = self
    bar.isTranslucent = true
    bar.tintColor = .label
    bar.unselectedItemTintColor = .secondaryLabel
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "update", let config = call.arguments as? [String: Any] {
        self?.update(config)
        result(nil)
      } else { result(FlutterMethodNotImplemented) }
    }
    NotificationCenter.default.addObserver(self, selector: #selector(accessibilityChanged),
      name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(accessibilityChanged),
      name: UIAccessibility.darkerSystemColorsStatusDidChangeNotification, object: nil)
    update(configuration)
  }

  func view() -> UIView { root }

  private func update(_ config: [String: Any]) {
    configuration = config
    root.overrideUserInterfaceStyle = (config["dark"] as? Bool ?? true) ? .dark : .light
    let opaque = (config["opaque"] as? Bool ?? false)
      || UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled
    if lastOpaque != opaque {
      // Preserve UIKit's default iOS 26 appearance. Only override for accessibility.
      let appearance = UITabBarAppearance()
      if opaque { appearance.configureWithOpaqueBackground() }
      else { appearance.configureWithDefaultBackground() }
      bar.standardAppearance = appearance
      if #available(iOS 15.0, *) { bar.scrollEdgeAppearance = appearance }
      lastOpaque = opaque
    }
    let nextLabels = config["labels"] as? [String] ?? ["Home", "Journal", "Map", "Profile"]
    if labels != nextLabels {
      labels = nextLabels
      let symbols = ["house.fill", "book.closed.fill", "map.fill", "person.fill"]
      bar.setItems(labels.enumerated().map { index, title in
        UITabBarItem(title: title, image: UIImage(systemName: symbols[index]), tag: index)
      }, animated: false)
    }
    let index = config["index"] as? Int ?? 0
    if let items = bar.items, items.indices.contains(index) { bar.selectedItem = items[index] }
  }

  func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
    configuration["index"] = item.tag
    channel.invokeMethod("select", arguments: item.tag)
  }
  @objc private func accessibilityChanged() { update(configuration) }
  deinit {
    NotificationCenter.default.removeObserver(self)
    channel.setMethodCallHandler(nil)
  }
}

final class DreamGlassFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger
  init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64,
              arguments args: Any?) -> FlutterPlatformView {
    DreamNativeGlass(frame: frame, id: viewId, messenger: messenger,
                     configuration: args as? [String: Any] ?? [:])
  }
}

/// Transparent padding around native Liquid Glass controls so iOS 26's
/// elastic press-and-drag stretch can expand beyond the Flutter layout box
/// without hitting a square clip, while hit-testing stays inside the control.
final class DreamGlassRootView: UIView {
  var hitInset: CGFloat = 0
  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    bounds.insetBy(dx: hitInset, dy: hitInset).contains(point)
  }
}

/// System controls get iOS 26's glass interactions automatically. Older iOS uses
/// the corresponding native controls and system material, with no shader imitation.
final class DreamNativeGlass: NSObject, FlutterPlatformView {
  private let root: DreamGlassRootView
  private let channel: FlutterMethodChannel
  private let kind: String
  private let button = UIButton(type: .system)
  private let toggle = UISwitch()
  private let segments = UISegmentedControl()
  private let slider = UISlider()
  private let effect = UIVisualEffectView()
  private var configuration: [String: Any] = [:]
  private var segmentLabels: [String] = []
  private var lastMaterial: String?
  private let accent = UIColor(red: 0.44, green: 0.34, blue: 0.80, alpha: 1)
  private let heroAccent = UIColor(red: 0.50, green: 0.37, blue: 0.90, alpha: 1)

  init(frame: CGRect, id: Int64, messenger: FlutterBinaryMessenger,
       configuration: [String: Any]) {
    root = DreamGlassRootView(frame: frame)
    kind = configuration["kind"] as? String ?? "surface"
    let bleed = CGFloat((configuration["bleed"] as? NSNumber)?.doubleValue ?? 0)
    channel = FlutterMethodChannel(name: "dreamspace/native-glass/\(id)",
                                   binaryMessenger: messenger)
    super.init()
    root.backgroundColor = .clear
    root.clipsToBounds = false
    root.hitInset = bleed
    let content: UIView
    switch kind {
    case "button":
      content = button
      button.clipsToBounds = false
      button.addTarget(self, action: #selector(buttonTapped), for: .touchUpInside)
    case "switch":
      content = toggle
      toggle.clipsToBounds = false
      toggle.onTintColor = accent
      toggle.addTarget(self, action: #selector(toggleChanged), for: .valueChanged)
    case "segments":
      content = segments
      segments.clipsToBounds = false
      segments.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)
    case "slider":
      content = slider
      slider.clipsToBounds = false
      slider.minimumTrackTintColor = accent
      slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
    default:
      content = effect
      root.isUserInteractionEnabled = false
      root.accessibilityElementsHidden = true
    }
    content.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(content)
    if kind == "switch" {
      NSLayoutConstraint.activate([
        content.centerXAnchor.constraint(equalTo: root.centerXAnchor),
        content.centerYAnchor.constraint(equalTo: root.centerYAnchor)
      ])
    } else {
      NSLayoutConstraint.activate([
        content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: bleed),
        content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -bleed),
        content.topAnchor.constraint(equalTo: root.topAnchor, constant: bleed),
        content.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -bleed)
      ])
    }
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "update", let config = call.arguments as? [String: Any] {
        self?.update(config)
        result(nil)
      } else { result(FlutterMethodNotImplemented) }
    }
    for name in [UIAccessibility.reduceTransparencyStatusDidChangeNotification,
                 UIAccessibility.darkerSystemColorsStatusDidChangeNotification,
                 UIAccessibility.reduceMotionStatusDidChangeNotification] {
      NotificationCenter.default.addObserver(self, selector: #selector(accessibilityChanged),
                                             name: name, object: nil)
    }
    update(configuration)
  }

  func view() -> UIView { root }

  private func update(_ config: [String: Any]) {
    configuration = config
    let dark = config["dark"] as? Bool ?? true
    root.overrideUserInterfaceStyle = dark ? .dark : .light
    let bleed = CGFloat((config["bleed"] as? NSNumber)?.doubleValue ?? 0)
    root.hitInset = bleed
    let opaque = (config["opaque"] as? Bool ?? false)
      || UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled
    let reduced = (config["reducedMotion"] as? Bool ?? false) || UIAccessibility.isReduceMotionEnabled
    let enabled = config["enabled"] as? Bool ?? true
    let label = config["label"] as? String ?? ""
    let scale = CGFloat((config["textScale"] as? NSNumber)?.doubleValue ?? 1)
    switch kind {
    case "button":
      let prominent = config["prominent"] as? Bool ?? false
      let selected = config["selected"] as? Bool ?? false
      let large = config["large"] as? Bool ?? false
      let compact = config["compact"] as? Bool ?? false
      let showCheckmark = config["showCheckmark"] as? Bool ?? true
      var customTint: UIColor?
      if let argb = (config["tintColor"] as? NSNumber)?.uint32Value {
        let a = CGFloat((argb >> 24) & 0xff) / 255.0
        let r = CGFloat((argb >> 16) & 0xff) / 255.0
        let g = CGFloat((argb >> 8) & 0xff) / 255.0
        let b = CGFloat(argb & 0xff) / 255.0
        customTint = UIColor(red: r, green: g, blue: b, alpha: a)
      }
      let customIconSize = (config["iconSize"] as? NSNumber)?.doubleValue
      if #available(iOS 15.0, *) {
        var appearance: UIButton.Configuration
        if !(config["glass"] as? Bool ?? true) {
          appearance = .plain()
        } else if #available(iOS 26.0, *), !opaque {
          appearance = prominent ? .prominentGlass() : .glass()
        } else {
          appearance = prominent ? .filled() : .gray()
        }
        appearance.cornerStyle = .capsule
        if prominent {
          appearance.baseForegroundColor = .white
          appearance.baseBackgroundColor = customTint ?? (large ? heroAccent : accent)
        } else if let customTint {
          appearance.baseForegroundColor = customTint
        } else if selected {
          appearance.baseForegroundColor = dark
            ? UIColor(red: 0.78, green: 0.70, blue: 1.0, alpha: 1)
            : accent
        } else {
          appearance.baseForegroundColor = .label
        }
        let symbol = config["symbol"] as? String
        appearance.image = symbol.flatMap { UIImage(systemName: $0) }
          ?? (selected && showCheckmark ? UIImage(systemName: "checkmark") : nil)
        appearance.imagePadding = large ? 10 : 8
        let symbolPointSize = customIconSize.map { CGFloat($0) * min(scale, 1.3) }
          ?? ((large ? 20 : 18) * min(scale, 1.5))
        appearance.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
          pointSize: symbolPointSize,
          weight: large ? .semibold : .medium
        )
        appearance.title = symbol == nil || (config["showIconLabel"] as? Bool ?? false) ? label : nil
        if compact {
          appearance.titleLineBreakMode = .byTruncatingTail
        }
        appearance.showsActivityIndicator = config["busy"] as? Bool ?? false
        appearance.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
          var outgoing = incoming
          let baseSize: CGFloat = large ? 16 : (compact ? 13 : 14.5)
          let effectiveScale = compact ? min(scale, 1.4) : scale
          outgoing.font = UIFont.systemFont(
            ofSize: baseSize * effectiveScale,
            weight: compact && !selected ? .medium : .semibold
          )
          return outgoing
        }
        appearance.contentInsets = large
          ? NSDirectionalEdgeInsets(top: 15, leading: 22, bottom: 15, trailing: 22)
          : compact
          ? NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
          : NSDirectionalEdgeInsets(top: 8, leading: 13, bottom: 8, trailing: 13)
        button.configuration = appearance
      } else {
        if let symbol = config["symbol"] as? String {
          button.setImage(UIImage(systemName: symbol), for: .normal)
          button.setTitle(nil, for: .normal)
        } else { button.setTitle(label, for: .normal) }
        button.backgroundColor = prominent ? (large ? heroAccent : accent) : .secondarySystemBackground
        button.layer.cornerRadius = large ? 28 : 24
      }
      button.isEnabled = enabled
      button.isSelected = selected
      button.accessibilityLabel = label
      button.accessibilityTraits = selected ? [.button, .selected] : [.button]
    case "switch":
      toggle.isEnabled = enabled
      toggle.setOn(config["value"] as? Bool ?? false, animated: false)
      toggle.accessibilityLabel = label
    case "segments":
      let titles = config["labels"] as? [String] ?? []
      if segmentLabels != titles {
        segmentLabels = titles
        segments.removeAllSegments()
        for (index, title) in titles.enumerated() {
          segments.insertSegment(withTitle: title, at: index, animated: false)
        }
      }
      segments.selectedSegmentIndex = config["index"] as? Int ?? 0
      segments.isEnabled = enabled
      segments.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 13.5 * scale, weight: .medium)], for: .normal)
    case "slider":
      slider.minimumValue = 0
      slider.maximumValue = 100
      slider.value = (config["value"] as? NSNumber)?.floatValue ?? 0
      slider.isEnabled = enabled
      slider.accessibilityLabel = label
    default:
      let radius = CGFloat((config["radius"] as? NSNumber)?.doubleValue ?? 24)
      let clear = config["clear"] as? Bool ?? false
      if #available(iOS 26.0, *) {
        effect.cornerConfiguration = .corners(radius: .fixed(Double(radius)))
        effect.clipsToBounds = false
      } else {
        effect.layer.cornerRadius = radius
        effect.layer.cornerCurve = .continuous
        effect.clipsToBounds = true
      }
      let material = "\(opaque)-\(reduced)-\(clear)"
      if lastMaterial != material {
        effect.backgroundColor = opaque ? .secondarySystemBackground : .clear
        if opaque { effect.effect = nil }
        else if #available(iOS 26.0, *) {
          let glass = UIGlassEffect(style: clear ? .clear : .regular)
          glass.isInteractive = false
          effect.effect = glass
        } else { effect.effect = UIBlurEffect(style: .systemMaterial) }
        lastMaterial = material
      }
    }
  }

  @objc private func buttonTapped() { channel.invokeMethod("change", arguments: true) }
  @objc private func toggleChanged() { channel.invokeMethod("change", arguments: toggle.isOn) }
  @objc private func segmentChanged() { channel.invokeMethod("change", arguments: segments.selectedSegmentIndex) }
  @objc private func sliderChanged() {
    let value = (slider.value / 5).rounded() * 5
    slider.value = value
    channel.invokeMethod("change", arguments: Int(value))
  }
  @objc private func accessibilityChanged() { update(configuration) }
  deinit {
    NotificationCenter.default.removeObserver(self)
    channel.setMethodCallHandler(nil)
  }
}

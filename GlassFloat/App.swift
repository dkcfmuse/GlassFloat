import ActivityKit
import AVFoundation
import AVKit
import UIKit

// MARK: - 悬浮窗（VideoCall PiP）：左指标，右从上到下 帧率/时间/日期

final class FloatViewController: AVPictureInPictureVideoCallViewController {
    private var labels: [String: UILabel] = [:]
    private var hstack: UIStackView?
    private var cardContent: UIView!
    private var blurView: UIVisualEffectView!
    private var cardView: UIView!
    private var bigFpsLabel: UILabel!
    private var bigTimeLabel: UILabel!
    private var bigDateLabel: UILabel!
    private var rightPane: UIView!
    private var divider: UIView!
    private var memBarBg: UIView!
    private var memBarFill: UIView!
    private var link: CADisplayLink?
    private var lastTs: TimeInterval = 0
    private var accum = 0.0
    private var count = 0
    private(set) var fps = 0.0
    private let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM月dd日 EEE"
        return f
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = CGSize(width: 260, height: 150)
        view.backgroundColor = .clear
        view.isOpaque = false

        cardView = UIView()
        cardView.backgroundColor = .clear
        cardView.layer.cornerRadius = 18
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 1
        cardView.clipsToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cardView)
        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            cardView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            cardView.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            cardView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),
        ])

        blurView = UIVisualEffectView(
            effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        cardContent = UIView()
        cardContent.backgroundColor = .clear
        for v in [blurView!, cardContent!] {
            v.translatesAutoresizingMaskIntoConstraints = false
            cardView.addSubview(v)
            NSLayoutConstraint.activate([
                v.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
                v.topAnchor.constraint(equalTo: cardView.topAnchor),
                v.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            ])
        }

        memBarBg = UIView()
        memBarBg.backgroundColor = UIColor(white: 1, alpha: 0.25)
        memBarBg.layer.cornerRadius = 2.5
        memBarBg.clipsToBounds = true
        memBarFill = UIView()
        memBarFill.backgroundColor = UIColor(red: 0.3, green: 0.95, blue: 0.85, alpha: 1)
        memBarBg.addSubview(memBarFill)
        memBarBg.heightAnchor.constraint(equalToConstant: 5).isActive = true

        func bigLabel(size: CGFloat, weight: UIFont.Weight, color: UIColor) -> UILabel {
            let l = UILabel()
            l.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
            l.textColor = color
            l.textAlignment = .center
            l.adjustsFontSizeToFitWidth = true
            l.minimumScaleFactor = 0.5
            l.layer.shadowColor = UIColor.black.cgColor
            l.layer.shadowOpacity = 0.55
            l.layer.shadowRadius = 3
            l.layer.shadowOffset = CGSize(width: 0, height: 1)
            return l
        }
        // 右侧：帧率（上）→ 时间 → 日期（下）
        bigFpsLabel = bigLabel(size: 30, weight: .bold,
                               color: UIColor(red: 0.45, green: 0.95, blue: 0.85, alpha: 1))
        bigFpsLabel.text = "-- FPS"
        bigTimeLabel = bigLabel(size: 28, weight: .bold, color: .white)
        bigTimeLabel.text = "--:--:--"
        bigDateLabel = bigLabel(size: 14, weight: .semibold,
                                color: UIColor(white: 1, alpha: 0.92))
        bigDateLabel.text = "--"
        let rightStack = UIStackView(arrangedSubviews: [bigFpsLabel, bigTimeLabel, bigDateLabel])
        rightStack.axis = .vertical
        rightStack.spacing = 3
        rightStack.alignment = .center
        rightPane = UIView()
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightPane.addSubview(rightStack)
        NSLayoutConstraint.activate([
            rightStack.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            rightStack.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            rightStack.centerYAnchor.constraint(equalTo: rightPane.centerYAnchor),
        ])

        divider = UIView()
        divider.backgroundColor = UIColor(white: 1, alpha: 0.35)
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true

        applyOpacity()
        rebuildRows()

        link = CADisplayLink(target: self, selector: #selector(onFrame(_:)))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        link?.add(to: .main, forMode: .common)
    }

    private func applyOpacity() {
        let o = Settings.glassOpacity
        // 透明化：滑杆直接控制毛玻璃层 alpha，0 时彻底隐藏毛玻璃，
        // 只剩文字浮在系统画中画容器上（容器底色由系统决定，App 改不了）。
        blurView.alpha = CGFloat(o)
        blurView.isHidden = o <= 0.01
        view.backgroundColor = .clear
        view.isOpaque = false
        cardView.backgroundColor = .clear
        cardView.isOpaque = false
        cardContent.backgroundColor = .clear
        cardContent.isOpaque = false
        cardView.layer.borderColor = UIColor(white: 1, alpha: 0.45 * o).cgColor
        divider.alpha = CGFloat(o)
        divider.isHidden = o <= 0.01
    }

    func rebuildRows() {
        guard cardContent != nil else { return }
        applyOpacity()
        hstack?.removeFromSuperview()
        labels.removeAll()
        // 左侧只剩其余指标（帧率/时间/日期在右侧大字区）
        let enabled = Settings.items.map(\.key).filter {
            !["fps", "time", "date"].contains($0) && Settings.enabled($0)
        }
        let n = enabled.count
        let fontSize: CGFloat = n <= 5 ? 13 : n <= 8 ? 11.5 : n <= 11 ? 10 : 9
        var rows: [UIView] = []
        for key in enabled {
            let l = UILabel()
            l.font = .monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
            l.textColor = UIColor(white: 1, alpha: 0.97)
            l.layer.shadowColor = UIColor.black.cgColor
            l.layer.shadowOpacity = 0.55
            l.layer.shadowRadius = 3
            l.layer.shadowOffset = CGSize(width: 0, height: 1)
            l.adjustsFontSizeToFitWidth = true
            l.minimumScaleFactor = 0.6
            l.text = "--"
            labels[key] = l
            rows.append(l)
            if key == "memory", n <= 7 { rows.append(memBarBg) }
        }
        if rows.isEmpty {
            let l = UILabel()
            l.text = "在设置里勾选指标"
            l.font = .systemFont(ofSize: 11, weight: .medium)
            l.textColor = UIColor(white: 1, alpha: 0.85)
            rows.append(l)
        }
        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.spacing = n <= 5 ? 4 : 2.5
        stack.alignment = .leading

        bigFpsLabel.isHidden = !Settings.enabled("fps")
        bigTimeLabel.isHidden = !Settings.enabled("time")
        bigDateLabel.isHidden = !Settings.enabled("date")
        let showRight = !bigFpsLabel.isHidden || !bigTimeLabel.isHidden || !bigDateLabel.isHidden
        rightPane.isHidden = !showRight
        divider.isHidden = !showRight

        var cols: [UIView] = [stack]
        if showRight { cols += [divider, rightPane] }
        let hs = UIStackView(arrangedSubviews: cols)
        hs.axis = .horizontal
        hs.spacing = 10
        hs.alignment = .center
        hs.translatesAutoresizingMaskIntoConstraints = false
        cardContent.addSubview(hs)
        NSLayoutConstraint.activate([
            hs.leadingAnchor.constraint(equalTo: cardContent.leadingAnchor, constant: 12),
            hs.trailingAnchor.constraint(equalTo: cardContent.trailingAnchor, constant: -12),
            hs.centerYAnchor.constraint(equalTo: cardContent.centerYAnchor),
            hs.topAnchor.constraint(greaterThanOrEqualTo: cardContent.topAnchor, constant: 5),
            hs.bottomAnchor.constraint(lessThanOrEqualTo: cardContent.bottomAnchor, constant: -5),
        ])
        if showRight {
            rightPane.widthAnchor.constraint(equalTo: hs.widthAnchor, multiplier: 0.46).isActive = true
        }
        hstack = hs
    }

    @objc private func onFrame(_ link: CADisplayLink) {
        if lastTs > 0 {
            let dt = link.timestamp - lastTs
            if dt > 0, dt < 0.5 { accum += 1 / dt; count += 1 }
            if count >= 15 { fps = accum / Double(count); accum = 0; count = 0 }
        }
        lastTs = link.timestamp
    }

    func update(metrics m: Metrics, formatter fmt: DateFormatter) {
        guard isViewLoaded else { return }
        let now = Date()
        let fps = self.fps > 0 ? self.fps : m.fps
        bigFpsLabel.text = String(format: "%.0f FPS", fps)
        bigTimeLabel.text = fmt.string(from: now)
        bigDateLabel.text = dateFmt.string(from: now)
        func set(_ text: String, _ key: String) { labels[key]?.text = text }
        set("温度 \(m.tempDisplay)", "temp")
        set("↓ \(formatRate(m.downRate))", "netDown")
        set("↑ \(formatRate(m.upRate))", "netUp")
        set(String(format: "内存 %.1f/%.1fG %.0f%%", m.memUsedGB, m.memTotalGB, m.memPercent), "memory")
        set(String(format: "CPU %.0f%%", m.cpuPercent), "cpu")
        set("电池 \(m.batteryText)", "battery")
        set("网络 \(m.networkText)", "network")
        set("存储 \(m.storageText)", "storage")
        set("运行 \(m.uptimeText)", "uptime")
        set(String(format: "亮度 %.0f%%", UIScreen.main.brightness * 100), "brightness")
        set("内存压力 \(m.memPressureText)", "memPressure")
        set("线程 \(m.threadCount)", "threads")
        if memBarBg.superview != nil, memBarBg.bounds.width > 0 {
            var f = memBarBg.bounds
            f.size.width *= CGFloat(min(1, max(0, m.memPercent / 100)))
            memBarFill.frame = f
        }
    }
}

// MARK: - 设置页

final class SettingsViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.07, green: 0.09, blue: 0.30, alpha: 1)
        let title = UILabel()
        title.text = "悬浮窗显示设置"
        title.font = .systemFont(ofSize: 26, weight: .heavy)
        title.textColor = .white
        let hint = UILabel()
        hint.text = "帧率、时间、日期在悬浮窗右侧大字显示（帧率在最上面），其余指标在左侧。改完立即生效，勾得越多字越小。双击主界面或点「双击上岛」按钮可把帧率+流量送上灵动岛。"
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = UIColor(white: 1, alpha: 0.7)
        hint.numberOfLines = 0

        var rows: [UIView] = [title, hint]

        let opTitle = UILabel()
        opTitle.text = "悬浮窗透明度（玻璃不透明度）"
        opTitle.font = .systemFont(ofSize: 17, weight: .medium)
        opTitle.textColor = .white
        let slider = UISlider()
        slider.minimumValue = 0
        slider.maximumValue = 100
        slider.value = Float(Settings.glassOpacity * 100)
        slider.addTarget(self, action: #selector(opacityChanged(_:)), for: .valueChanged)
        let opValue = UILabel()
        opValue.text = String(format: "%.0f%%", slider.value)
        opValue.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        opValue.textColor = .white
        opValue.tag = 1001
        let sliderRow = UIStackView(arrangedSubviews: [slider, opValue])
        sliderRow.axis = .horizontal
        sliderRow.spacing = 12
        sliderRow.alignment = .center
        let opHint = UILabel()
        opHint.text = "0% 最透明（只剩文字），100% 毛玻璃最实。文字始终清晰不跟着变淡。"
        opHint.font = .systemFont(ofSize: 12)
        opHint.textColor = UIColor(white: 1, alpha: 0.65)
        opHint.numberOfLines = 0
        rows += [opTitle, sliderRow, opHint]

        for item in Settings.items {
            let l = UILabel()
            l.text = item.title
            l.font = .systemFont(ofSize: 17, weight: .medium)
            l.textColor = .white
            let sw = UISwitch()
            sw.isOn = Settings.enabled(item.key)
            sw.accessibilityIdentifier = item.key
            sw.addTarget(self, action: #selector(toggled(_:)), for: .valueChanged)
            let row = UIStackView(arrangedSubviews: [l, sw])
            row.axis = .horizontal
            row.alignment = .center
            rows.append(row)
        }

        let card = UIVisualEffectView(
            effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor(white: 1, alpha: 0.45).cgColor
        card.clipsToBounds = true
        let author = UILabel()
        author.text = "作者：大口吃饭\n抖音 @大口吃饭网络"
        author.numberOfLines = 0
        author.font = .systemFont(ofSize: 17, weight: .semibold)
        author.textColor = .white
        author.textAlignment = .center
        author.translatesAutoresizingMaskIntoConstraints = false
        card.contentView.addSubview(author)
        NSLayoutConstraint.activate([
            author.centerXAnchor.constraint(equalTo: card.contentView.centerXAnchor),
            author.centerYAnchor.constraint(equalTo: card.contentView.centerYAnchor),
            card.heightAnchor.constraint(equalToConstant: 84),
        ])
        rows.append(card)

        let done = UIButton(type: .system)
        done.setTitle("完成", for: .normal)
        done.titleLabel?.font = .systemFont(ofSize: 18, weight: .bold)
        done.setTitleColor(.white, for: .normal)
        done.backgroundColor = UIColor(red: 0.25, green: 0.45, blue: 1, alpha: 0.85)
        done.layer.cornerRadius = 24
        done.layer.cornerCurve = .continuous
        done.addTarget(self, action: #selector(close), for: .touchUpInside)
        done.heightAnchor.constraint(equalToConstant: 50).isActive = true
        rows.append(done)

        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.spacing = 16
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: g.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: g.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: g.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: g.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48),
        ])
    }

    @objc private func opacityChanged(_ slider: UISlider) {
        Settings.glassOpacity = Double(slider.value) / 100
        (view.viewWithTag(1001) as? UILabel)?.text = String(format: "%.0f%%", slider.value)
    }

    @objc private func toggled(_ sw: UISwitch) {
        if let key = sw.accessibilityIdentifier { Settings.setEnabled(key, sw.isOn) }
    }

    @objc private func close() { dismiss(animated: true) }
}

// MARK: - 主界面

final class ViewController: UIViewController, AVPictureInPictureControllerDelegate, UIGestureRecognizerDelegate {
    private let metrics = Metrics()
    private var displayLink: CADisplayLink?
    private var lastFrameTime: TimeInterval = 0
    private var fpsAccum = 0.0
    private var fpsCount = 0
    private var timer: Timer?
    private let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    private var timeLabel: UILabel!, fpsLabel: UILabel!, tempLabel: UILabel!
    private var netLabel: UILabel!, memLabel: UILabel!, statusLabel: UILabel!
    private var memBarFill: UIView!
    private var pipButton: UIButton!
    private var islandButton: UIButton!
    private var pipController: AVPictureInPictureController?
    private var floatVC: FloatViewController!
    private var sourceView: UIView!
    private var previewLabel: UILabel!
    private var audioEngine: AVAudioEngine?
    private var activity: Activity<GlassFloatAttributes>?
    private var lastActivityUpdate: TimeInterval = 0
    private var pipActive = false
    private var pipStopping = false

    override func viewDidLoad() {
        super.viewDidLoad()
        buildUI()
        setupPiP()
        // 双击上岛/下岛：手势挂在根视图并允许与 ScrollView/按钮同时识别，
        // 不吞触摸，避免被滚动视图和按钮吃掉（2.0 双击无反应的原因）。
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        doubleTap.delegate = self
        view.addGestureRecognizer(doubleTap)
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsChanged),
            name: Settings.changedNotification, object: nil)

        displayLink = CADisplayLink(target: self, selector: #selector(onFrame(_:)))
        displayLink?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        displayLink?.add(to: .main, forMode: .common)

        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.onTick()
        }
        timer?.tolerance = 0.05
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        onTick()
    }

    @objc private func settingsChanged() {
        floatVC.rebuildRows()
        floatVC.update(metrics: metrics, formatter: fmt)
    }

    @objc private func openSettings() {
        let vc = SettingsViewController()
        vc.modalPresentationStyle = .pageSheet
        present(vc, animated: true)
    }

    @objc private func onFrame(_ link: CADisplayLink) {
        if lastFrameTime > 0 {
            let dt = link.timestamp - lastFrameTime
            if dt > 0, dt < 0.5 { fpsAccum += 1 / dt; fpsCount += 1 }
            if fpsCount >= 15 {
                metrics.fps = fpsAccum / Double(fpsCount)
                fpsAccum = 0; fpsCount = 0
            }
        }
        lastFrameTime = link.timestamp
    }

    private func onTick() {
        metrics.sample()
        timeLabel.text = fmt.string(from: Date())
        fpsLabel.text = String(format: "%.0f FPS", metrics.fps)
        tempLabel.text = metrics.tempDisplay
        netLabel.text = "↓ \(formatRate(metrics.downRate))   ↑ \(formatRate(metrics.upRate))"
        memLabel.text = String(format: "%.2f / %.1f GB · %.0f%%",
                               metrics.memUsedGB, metrics.memTotalGB, metrics.memPercent)
        if let barBg = memBarFill.superview {
            var f = memBarFill.frame
            f.size.width = barBg.bounds.width * CGFloat(min(1, max(0, metrics.memPercent / 100)))
            memBarFill.frame = f
        }
        floatVC.update(metrics: metrics, formatter: fmt)
        previewLabel.text = "悬浮窗预览（双击上岛）  \(fmt.string(from: Date())) · \(Int(metrics.fps.rounded())) FPS"
        updateActivityIfNeeded()
    }

    // MARK: 灵动岛实时活动

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    @objc private func doubleTapped() {
        statusLabel.text = "检测到双击，正在处理上岛…"
        toggleIsland()
    }

    @objc func toggleIsland() {
        if activity != nil {
            endIsland()
        } else {
            startIsland()
        }
    }

    private func islandState() -> GlassFloatAttributes.ContentState {
        .init(fps: Int(metrics.fps.rounded()),
              downText: formatRate(metrics.downRate),
              upText: formatRate(metrics.upRate),
              timeText: fmt.string(from: Date()))
    }

    private func startIsland() {
        let enabled = ActivityAuthorizationInfo().areActivitiesEnabled
        guard enabled else {
            statusLabel.text = "上岛失败：系统实时活动开关是关的（areActivitiesEnabled=false）。去 设置 → 液态悬浮窗 → 实时活动 打开；若设置里没有这一项，说明侧载签名把扩展弄丢了，截图反馈。"
            return
        }
        // 已有活动（比如上次没结束）直接接管，避免重复 request 报错
        if let existing = Activity<GlassFloatAttributes>.activities.first {
            activity = existing
            islandButton.setTitle("下岛（结束灵动岛）", for: .normal)
            statusLabel.text = "已上岛（接管已有实时活动）：左边帧率、右边流量。"
            return
        }
        do {
            activity = try Activity.request(
                attributes: GlassFloatAttributes(title: "液态悬浮窗"),
                content: .init(state: islandState(), staleDate: nil),
                pushType: nil)
            islandButton.setTitle("下岛（结束灵动岛）", for: .normal)
            statusLabel.text = "已上岛：灵动岛左边帧率、右边流量，锁屏也有。再双击或点按钮下岛。岛上刷新受系统限流，可能不是每秒跳。若岛上没出现，截图本页反馈。"
        } catch {
            let e = error as NSError
            statusLabel.text = "上岛失败：\(e.domain) 代码\(e.code) \(e.localizedDescription)。截图本页反馈。"
        }
    }

    private func endIsland() {
        guard let activity else { return }
        self.activity = nil
        islandButton.setTitle("双击上岛（灵动岛帧率+流量）", for: .normal)
        statusLabel.text = "已下岛。"
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private func updateActivityIfNeeded() {
        guard let activity else { return }
        let now = Date.timeIntervalSinceReferenceDate
        // 实时活动更新受系统限流，1 秒一次足够，再快会被合并/丢弃
        guard now - lastActivityUpdate >= 1 else { return }
        lastActivityUpdate = now
        let state = islandState()
        Task { await activity.update(.init(state: state, staleDate: nil)) }
    }

    // MARK: UI

    private func glassCard(title: String, valueLabel: inout UILabel?) -> UIView {
        let card = UIVisualEffectView(
            effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        card.layer.cornerRadius = 26
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor(white: 1, alpha: 0.45).cgColor
        card.clipsToBounds = true
        let t = UILabel()
        t.text = title
        t.font = .systemFont(ofSize: 14, weight: .semibold)
        t.textColor = UIColor(white: 1, alpha: 0.7)
        let v = UILabel()
        v.font = .monospacedDigitSystemFont(ofSize: 26, weight: .bold)
        v.textColor = .white
        v.adjustsFontSizeToFitWidth = true
        v.minimumScaleFactor = 0.6
        for sub in [t, v] {
            sub.translatesAutoresizingMaskIntoConstraints = false
            card.contentView.addSubview(sub)
        }
        NSLayoutConstraint.activate([
            t.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor, constant: 18),
            t.topAnchor.constraint(equalTo: card.contentView.topAnchor, constant: 14),
            v.leadingAnchor.constraint(equalTo: t.leadingAnchor),
            v.trailingAnchor.constraint(lessThanOrEqualTo: card.contentView.trailingAnchor, constant: -14),
            v.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 6),
            v.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor, constant: -16),
        ])
        valueLabel = v
        return card
    }

    private func buildUI() {
        let bg = CAGradientLayer()
        bg.colors = [UIColor(red: 0.04, green: 0.06, blue: 0.28, alpha: 1).cgColor,
                     UIColor(red: 0.32, green: 0.08, blue: 0.52, alpha: 1).cgColor,
                     UIColor(red: 0.03, green: 0.42, blue: 0.62, alpha: 1).cgColor]
        bg.startPoint = CGPoint(x: 0, y: 0)
        bg.endPoint = CGPoint(x: 1, y: 1)
        bg.frame = view.bounds
        view.layer.insertSublayer(bg, at: 0)
        for spec in [(-60.0, 120.0, 260.0, UIColor(red: 0.2, green: 0.6, blue: 1, alpha: 0.5)),
                     (240.0, 520.0, 300.0, UIColor(red: 0.9, green: 0.3, blue: 1, alpha: 0.4))] {
            let blob = UIView(frame: CGRect(x: spec.0, y: spec.1, width: spec.2, height: spec.2))
            blob.backgroundColor = spec.3
            blob.layer.cornerRadius = spec.2 / 2
            blob.alpha = 0.55
            view.addSubview(blob)
        }

        let title = UILabel()
        title.text = "液态悬浮窗"
        title.font = .systemFont(ofSize: 34, weight: .heavy)
        title.textColor = .white
        let sub = UILabel()
        sub.text = "时间 · 帧率 · 温度 · 流量 · 内存"
        sub.font = .systemFont(ofSize: 15, weight: .medium)
        sub.textColor = UIColor(white: 1, alpha: 0.75)

        var tl: UILabel?, fl: UILabel?, te: UILabel?, nl: UILabel?, ml: UILabel?
        let timeCard = glassCard(title: "时间", valueLabel: &tl); timeLabel = tl
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 44, weight: .bold)
        let fpsCard = glassCard(title: "帧率（屏幕刷新）", valueLabel: &fl); fpsLabel = fl
        let tempCard = glassCard(title: "温度 / 热状态", valueLabel: &te); tempLabel = te
        let netCard = glassCard(title: "流量（Wi-Fi+蜂窝）", valueLabel: &nl); netLabel = nl
        let memCard = glassCard(title: "内存占用", valueLabel: &ml); memLabel = ml

        let barBg = UIView()
        barBg.backgroundColor = UIColor(white: 1, alpha: 0.22)
        barBg.layer.cornerRadius = 5
        barBg.clipsToBounds = true
        memBarFill = UIView()
        memBarFill.backgroundColor = UIColor(red: 0.3, green: 0.95, blue: 0.85, alpha: 1)
        barBg.addSubview(memBarFill)
        barBg.translatesAutoresizingMaskIntoConstraints = false
        (memCard as! UIVisualEffectView).contentView.addSubview(barBg)
        NSLayoutConstraint.activate([
            barBg.leadingAnchor.constraint(equalTo: (memCard as! UIVisualEffectView).contentView.leadingAnchor, constant: 18),
            barBg.trailingAnchor.constraint(equalTo: (memCard as! UIVisualEffectView).contentView.trailingAnchor, constant: -18),
            barBg.heightAnchor.constraint(equalToConstant: 10),
            barBg.bottomAnchor.constraint(equalTo: (memCard as! UIVisualEffectView).contentView.bottomAnchor, constant: -14),
        ])

        pipButton = UIButton(type: .system)
        pipButton.setTitle("开启悬浮窗（画中画）", for: .normal)
        pipButton.titleLabel?.font = .systemFont(ofSize: 19, weight: .bold)
        pipButton.setTitleColor(.white, for: .normal)
        pipButton.backgroundColor = UIColor(red: 0.25, green: 0.45, blue: 1, alpha: 0.85)
        pipButton.layer.cornerRadius = 28
        pipButton.layer.cornerCurve = .continuous
        pipButton.layer.borderWidth = 1
        pipButton.layer.borderColor = UIColor(white: 1, alpha: 0.6).cgColor
        pipButton.addTarget(self, action: #selector(togglePiP), for: .touchUpInside)

        islandButton = UIButton(type: .system)
        islandButton.setTitle("双击上岛（灵动岛帧率+流量）", for: .normal)
        islandButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .bold)
        islandButton.setTitleColor(.white, for: .normal)
        islandButton.backgroundColor = UIColor(red: 0.1, green: 0.7, blue: 0.6, alpha: 0.85)
        islandButton.layer.cornerRadius = 24
        islandButton.layer.cornerCurve = .continuous
        islandButton.layer.borderWidth = 1
        islandButton.layer.borderColor = UIColor(white: 1, alpha: 0.6).cgColor
        islandButton.addTarget(self, action: #selector(toggleIsland), for: .touchUpInside)
        islandButton.heightAnchor.constraint(equalToConstant: 50).isActive = true

        statusLabel = UILabel()
        statusLabel.numberOfLines = 0
        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = UIColor(white: 1, alpha: 0.7)
        statusLabel.text = "点「开启悬浮窗」后切到桌面或任意 App，小窗悬浮显示，可拖动贴边。双击本页或点上岛按钮，帧率+流量上灵动岛。\n帧率为屏幕刷新帧率；温度取不到电池温度时显示热状态与电量。"

        sourceView = UIView()
        sourceView.backgroundColor = UIColor(white: 1, alpha: 0.14)
        sourceView.layer.cornerRadius = 18
        sourceView.layer.cornerCurve = .continuous
        sourceView.layer.borderWidth = 1
        sourceView.layer.borderColor = UIColor(white: 1, alpha: 0.45).cgColor
        previewLabel = UILabel()
        previewLabel.font = .monospacedDigitSystemFont(ofSize: 16, weight: .semibold)
        previewLabel.textColor = .white
        previewLabel.textAlignment = .center
        previewLabel.adjustsFontSizeToFitWidth = true
        previewLabel.minimumScaleFactor = 0.7
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        sourceView.addSubview(previewLabel)
        NSLayoutConstraint.activate([
            previewLabel.centerXAnchor.constraint(equalTo: sourceView.centerXAnchor),
            previewLabel.centerYAnchor.constraint(equalTo: sourceView.centerYAnchor),
            sourceView.heightAnchor.constraint(equalToConstant: 52),
        ])

        let settingsButton = UIButton(type: .system)
        settingsButton.setTitle("设置悬浮窗显示内容", for: .normal)
        settingsButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .bold)
        settingsButton.setTitleColor(.white, for: .normal)
        settingsButton.backgroundColor = UIColor(white: 1, alpha: 0.18)
        settingsButton.layer.cornerRadius = 24
        settingsButton.layer.cornerCurve = .continuous
        settingsButton.layer.borderWidth = 1
        settingsButton.layer.borderColor = UIColor(white: 1, alpha: 0.5).cgColor
        settingsButton.addTarget(self, action: #selector(openSettings), for: .touchUpInside)
        settingsButton.heightAnchor.constraint(equalToConstant: 50).isActive = true

        let authorLabel = UILabel()
        authorLabel.text = "作者：大口吃饭 · 抖音 @大口吃饭网络"
        authorLabel.font = .systemFont(ofSize: 12)
        authorLabel.textColor = UIColor(white: 1, alpha: 0.6)
        authorLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews:
            [title, sub, timeCard, fpsCard, tempCard, netCard, memCard, sourceView,
             pipButton, islandButton, settingsButton, statusLabel, authorLabel])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: g.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: g.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: g.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: g.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -44),
            pipButton.heightAnchor.constraint(equalToConstant: 56),
        ])
    }

    // MARK: PiP

    private func setupPiP() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: .mixWithOthers)
        try? session.setActive(true)
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!
        engine.connect(player, to: engine.mainMixerNode, format: format)
        if let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000) {
            buf.frameLength = 8000
            try? engine.start()
            player.scheduleBuffer(buf, at: nil, options: .loops, completionHandler: nil)
            player.volume = 0.01
            player.play()
        }
        audioEngine = engine

        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            statusLabel.text = "此设备不支持画中画。"
            pipButton.isEnabled = false
            return
        }
        floatVC = FloatViewController()
        floatVC.preferredContentSize = CGSize(width: 260, height: 150)
        _ = floatVC.view
        let source = AVPictureInPictureController.ContentSource(
            activeVideoCallSourceView: sourceView, contentViewController: floatVC)
        pipController = AVPictureInPictureController(contentSource: source)
        pipController?.delegate = self
        pipController?.canStartPictureInPictureAutomaticallyFromInline = true
    }

    @objc private func togglePiP() {
        if pipActive || pipController?.isPictureInPictureActive == true {
            // 关闭：先关自动浮起（否则 stop 后切后台又被自动拉起，像关不掉），
            // 再 stop；didStop 回调里彻底销毁 controller 并重建一个干净的。
            pipStopping = true
            pipController?.canStartPictureInPictureAutomaticallyFromInline = false
            pipController?.stopPictureInPicture()
            statusLabel.text = "正在关闭悬浮窗…"
            // 兜底：3 秒还没收到 didStop 就强制销毁重建
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.pipStopping else { return }
                self.teardownPiP()
            }
        } else {
            if pipController == nil { setupPiP() }
            pipController?.canStartPictureInPictureAutomaticallyFromInline = true
            floatVC.update(metrics: metrics, formatter: fmt)
            pipController?.startPictureInPicture()
        }
    }

    private func teardownPiP() {
        pipStopping = false
        pipActive = false
        pipController?.delegate = nil
        pipController = nil
        audioEngine?.stop()
        audioEngine = nil
        pipButton.setTitle("开启悬浮窗（画中画）", for: .normal)
        statusLabel.text = "悬浮窗已关闭。"
        setupPiP()  // 重建干净的 controller，下次开启不受旧状态影响
    }

    func pictureInPictureControllerWillStartPictureInPicture(
        _ controller: AVPictureInPictureController) {
        pipActive = true
        pipButton.setTitle("关闭悬浮窗", for: .normal)
        statusLabel.text = "悬浮窗已开启，切到桌面或任意 App 即可看到，可拖动贴边。"
    }

    func pictureInPictureControllerDidStartPictureInPicture(
        _ controller: AVPictureInPictureController) {
        statusLabel.text = "悬浮窗已浮起。若小窗仍是黑色，请截图本页状态提示反馈。"
    }

    func pictureInPictureControllerWillStopPictureInPicture(
        _ controller: AVPictureInPictureController) {
        pipActive = false
        pipButton.setTitle("开启悬浮窗（画中画）", for: .normal)
    }

    func pictureInPictureControllerDidStopPictureInPicture(
        _ controller: AVPictureInPictureController) {
        if pipStopping {
            teardownPiP()
        } else {
            pipActive = false
            pipButton.setTitle("开启悬浮窗（画中画）", for: .normal)
            statusLabel.text = "悬浮窗已关闭。"
        }
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error) {
        pipActive = false
        pipButton.setTitle("开启悬浮窗（画中画）", for: .normal)
        statusLabel.text = "悬浮窗启动失败：\(error.localizedDescription)"
    }
}

// MARK: - App 入口

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = ViewController()
        window?.makeKeyAndVisible()
        return true
    }
}

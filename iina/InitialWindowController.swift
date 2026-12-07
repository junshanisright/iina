//
//  InitialWindowController.swift
//  iina
//
//  Created by lhc on 27/6/2017.
//  Copyright © 2017 lhc. All rights reserved.
//

import Cocoa
import QuickLookThumbnailing
import AVFoundation

fileprivate let ui = UIHelper(scope: "initial")

fileprivate extension NSUserInterfaceItemIdentifier {
  static let openFile = NSUserInterfaceItemIdentifier("openFile")
  static let openURL = NSUserInterfaceItemIdentifier("openURL")
  static let recentFile = NSUserInterfaceItemIdentifier("recentFile")
  static let libraryFile = NSUserInterfaceItemIdentifier("libraryFile")
}

fileprivate class GrayHighlightRowView: NSTableRowView {
  override func drawSelection(in dirtyRect: NSRect) {
    if self.selectionHighlightStyle != .none {
      let selectionRect = NSInsetRect(self.bounds, 0, 0)
      NSColor.initialWindowLastFileBackground.setFill()
      let selectionPath = NSBezierPath.init(roundedRect: selectionRect, xRadius: 4, yRadius: 4)
      selectionPath.fill()
    }
  }
}

class InitialWindowController: NSWindowController {
  weak var player: PlayerCore!

  var loaded = false

  var recentFilesTableView: NSTableView!
  var overlayView: NSView!
  var lastFileContainerView: InitialWindowViewActionButton!
  var lastFileIcon: NSImageView!
  var lastFileNameLabel: NSTextField!
  var lastPositionLabel: NSTextField!
  var recentFilesTableTopConstraint: NSLayoutConstraint!

  // 君山影音：启动视频管理界面（视频库）
  var libraryTableView: NSTableView!
  var libraryCountLabel: NSTextField!
  var libraryHintLabel: NSTextField!
  private var libraryVideos: [(url: URL, size: Int64, date: Date)] = []
  /// 君山影音：视频封面缩略图缓存（URL → 图片）
  private var libraryThumbnails: [URL: NSImage] = [:]
  /// 君山影音：已请求过缩略图的视频（避免重复请求）
  private var libraryThumbnailRequested: Set<URL> = []
  private var libraryScanToken = 0
  private let libraryScanQueue = DispatchQueue(label: "com.junshan.videoLibraryScan", qos: .userInitiated)
  var libraryHeaderTopConstraint: NSLayoutConstraint!
  static let libraryFoldersKey = "junshanVideoLibraryFolders"
  static let videoFileExtensions: Set<String> = [
    "mkv", "mp4", "avi", "mov", "wmv", "ts", "m2ts", "mts", "flv", "webm",
    "m4v", "mpg", "mpeg", "rmvb", "rm", "3gp", "vob", "ogv", "divx", "f4v",
  ]
  private static let libraryDateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd"
    return f
  }()

  private let observedPrefKeys: [Preference.Key] = [.themeMaterial]
  private var currentlyHoveredRow: GrayHighlightRowView?

  override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey : Any]?, context: UnsafeMutableRawPointer?) {
    guard let keyPath, let change else { return }

    switch keyPath {

    case Preference.Key.themeMaterial.rawValue:
      if let newValue = change[.newKey] as? Int {
        setMaterial(Preference.Theme(rawValue: newValue))
      }

    default:
      return
    }
  }

  lazy var recentDocuments: [URL] = {
    makeRecentDocumentsList()
  }()
  private var lastPlaybackURL: URL?

  init(playerCore: PlayerCore) {
    self.player = playerCore
    super.init(window: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func showWindow(_ sender: Any?) {
    if !loaded {
      createWindow()
    }
    super.showWindow(sender)
  }

  private func junshanDiagFile(_ msg: String) {
    let line = "\(Date()) \(msg)\n"
    if let f = fopen("/tmp/junshan_diag.txt", "a") { fputs(line, f); fclose(f) }
  }

  private func createWindow() {
    junshanDiagFile("createWindow START")
    let paddingH = CGFloat(30)

    let window = CommonWindow(
      contentRect: NSRect(x: 0, y: 0, width: 780, height: 620),
      styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.setFrameAutosaveName("IINAWelcomeWindow")
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isMovableByWindowBackground = true

    let contentView = InitialWindowContentView()
    window.contentView = contentView
    window.initialFirstResponder = contentView

    let mainView = NSView()
    mainView.translatesAutoresizingMaskIntoConstraints = false
    mainView.wantsLayer = true
    contentView.addSubview(mainView)
    mainView.padding(.all)

    let visualEffectView = NSVisualEffectView()
    visualEffectView.translatesAutoresizingMaskIntoConstraints = false
    visualEffectView.blendingMode = .behindWindow
    visualEffectView.material = .underWindowBackground
    visualEffectView.state = .active
    mainView.addSubview(visualEffectView)
    visualEffectView.padding(.all)

    self.overlayView = NSView()
    overlayView.translatesAutoresizingMaskIntoConstraints = false
    mainView.addSubview(overlayView)
    overlayView.padding(.all)

    let infoButton = NSButton()
    infoButton.translatesAutoresizingMaskIntoConstraints = false
    infoButton.bezelStyle = .circular
    infoButton.isBordered = false
    infoButton.controlSize = .large
    infoButton.image = .sf("info.circle")?.tinted(.systemOrange)
    infoButton.target = self
    infoButton.action = #selector(showBetaInfoPopover)
    mainView.addSubview(infoButton)
    infoButton.padding(.trailing(16), .top(16))

    // header

    let iconImage = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    let appIcon = ui.image(iconImage, size: 68)
    appIcon.translatesAutoresizingMaskIntoConstraints = false

    let iinaLabel = NSTextField(labelWithString: "IINA")
    iinaLabel.font = .systemFont(ofSize: 20, weight: .bold)
    let versionLabel = NSTextField(labelWithString: "")
    versionLabel.translatesAutoresizingMaskIntoConstraints = false
    versionLabel.textColor = .secondaryLabelColor

    let header = ui.hStack(spacing: 12, appIcon, ui.vStack(spacing: 4, iinaLabel, versionLabel))
    mainView.addSubview(header)
    header.padding(.top(48), .leading(paddingH - 6), .trailing(paddingH))

    // open button

    let openFileButton = ui.button("open", target: AppDelegate.shared,
                                   action: #selector(AppDelegate.openFile(_:)))
    let openURLButton = ui.button("open_url", target: AppDelegate.shared,
                                  action: #selector(AppDelegate.openURL(_:)))
    openFileButton.controlSize = .large
    openURLButton.controlSize = .large
    let actions = ui.hStack(spacing: 12, openFileButton, openURLButton)
    mainView.addSubview(actions)
    actions.padding(.top(64), .trailing(paddingH))

    // resume last file

    self.lastFileContainerView = InitialWindowViewActionButton()
    lastFileContainerView.translatesAutoresizingMaskIntoConstraints = false
    lastFileContainerView.size(height: 32)
    self.lastFileIcon = ui.image("clock.arrow.trianglehead.counterclockwise.rotate.90", "clock", size: 16)
    let resumeLabel = ui.label("resume", canCompress: false)
    self.lastFileNameLabel = NSTextField(labelWithString: "")
    lastFileNameLabel.translatesAutoresizingMaskIntoConstraints = false
    lastFileNameLabel.lineBreakMode = .byTruncatingMiddle
    lastFileNameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    self.lastPositionLabel = NSTextField(labelWithString: "")
    lastPositionLabel.translatesAutoresizingMaskIntoConstraints = false
    lastPositionLabel.textColor = .secondaryLabelColor
    lastPositionLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    let lastFileRow = ui.hStack(spacing: 6,
                                lastFileIcon, resumeLabel, lastFileNameLabel,
                                ui.flexibleSpace(),
                                lastPositionLabel)
    lastFileContainerView.addSubview(lastFileRow)
    lastFileRow.padding(.horizontal(10), .vertical(6))

    mainView.addSubview(lastFileContainerView)
    lastFileContainerView.spacing(.top(16), to: header).padding(.horizontal(paddingH))

    // ---- 视频库（君山影音 · 视频管理界面主区域）----

    let libraryTitle = NSTextField(labelWithString: "视频库")
    libraryTitle.font = .systemFont(ofSize: 14, weight: .semibold)
    self.libraryCountLabel = NSTextField(labelWithString: "正在扫描…")
    libraryCountLabel.textColor = .secondaryLabelColor
    libraryCountLabel.font = .systemFont(ofSize: 11)

    let chooseFolderButton = NSButton()
    chooseFolderButton.isBordered = false
    chooseFolderButton.image = .sf("folder.badge.plus", "folder") ?? NSImage(named: "folder")!
    chooseFolderButton.target = self
    chooseFolderButton.action = #selector(chooseLibraryFolder(_:))
    chooseFolderButton.toolTip = "选择视频文件夹"

    let refreshButton = NSButton()
    refreshButton.isBordered = false
    refreshButton.image = .sf("arrow.clockwise")
    refreshButton.target = self
    refreshButton.action = #selector(refreshLibrary(_:))
    refreshButton.toolTip = "重新扫描"

    let libraryHeader = ui.hStack(spacing: 8,
                                  libraryTitle, libraryCountLabel,
                                  ui.flexibleSpace(),
                                  chooseFolderButton, refreshButton)
    mainView.addSubview(libraryHeader)
    self.libraryHeaderTopConstraint = libraryHeader.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 24)
    libraryHeaderTopConstraint.isActive = true
    libraryHeader.padding(.leading(paddingH), .trailing(paddingH))

    self.libraryTableView = NSTableView()
    libraryTableView.headerView = nil
    libraryTableView.backgroundColor = .clear
    libraryTableView.rowHeight = 52
    libraryTableView.style = .plain
    libraryTableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    libraryTableView.addTableColumn(NSTableColumn(identifier: .libraryFile))
    let libraryScroll = NSScrollView()
    libraryScroll.translatesAutoresizingMaskIntoConstraints = false
    libraryScroll.drawsBackground = false
    libraryScroll.hasVerticalScroller = true
    libraryScroll.autohidesScrollers = true
    libraryScroll.documentView = libraryTableView
    mainView.addSubview(libraryScroll)
    libraryScroll.topAnchor.constraint(equalTo: libraryHeader.bottomAnchor, constant: 8).isActive = true
    libraryScroll.padding(.horizontal(paddingH - 6))

    self.libraryHintLabel = NSTextField(labelWithString: "暂无视频 · 点击右上角文件夹图标添加视频文件夹")
    libraryHintLabel.textColor = .secondaryLabelColor
    libraryHintLabel.font = .systemFont(ofSize: 12)
    libraryHintLabel.translatesAutoresizingMaskIntoConstraints = false
    libraryHintLabel.isHidden = true
    mainView.addSubview(libraryHintLabel)
    libraryHintLabel.topAnchor.constraint(equalTo: libraryScroll.topAnchor, constant: 40).isActive = true
    libraryHintLabel.centerXAnchor.constraint(equalTo: libraryScroll.centerXAnchor).isActive = true

    // ---- 最近播放 ----

    let recentTitle = NSTextField(labelWithString: "最近播放")
    recentTitle.font = .systemFont(ofSize: 12, weight: .medium)
    recentTitle.textColor = .secondaryLabelColor
    recentTitle.translatesAutoresizingMaskIntoConstraints = false
    mainView.addSubview(recentTitle)
    recentTitle.topAnchor.constraint(equalTo: libraryScroll.bottomAnchor, constant: 14).isActive = true
    recentTitle.padding(.leading(paddingH), .trailing(paddingH))

    // table

    self.recentFilesTableView = NSTableView()
    recentFilesTableView.headerView = nil
    recentFilesTableView.backgroundColor = .clear
    recentFilesTableView.rowHeight = 28
    recentFilesTableView.style = .plain
    recentFilesTableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    recentFilesTableView.addTableColumn(NSTableColumn(identifier: .recentFile))
    let scrollView = NSScrollView()
    scrollView.translatesAutoresizingMaskIntoConstraints = false
    scrollView.drawsBackground = false
    scrollView.hasVerticalScroller = true
    scrollView.autohidesScrollers = true
    scrollView.documentView = recentFilesTableView

    mainView.addSubview(scrollView)
    scrollView.topAnchor.constraint(equalTo: recentTitle.bottomAnchor, constant: 6).isActive = true
    scrollView.heightAnchor.constraint(equalToConstant: 110).isActive = true
    scrollView.padding(.bottom(20), .horizontal(paddingH - 6))

    self.window = window
    // make the content view the first responder, so key events are received by keyDown()
    recentFilesTableView.refusesFirstResponder = true
    window.autorecalculatesKeyViewLoop = false
    window.initialFirstResponder = contentView
    window.makeFirstResponder(nil)

    loaded = true
    junshanDiagFile("createWindow END")
    appIcon.unregisterDraggedTypes()
    contentView.registerForDraggedTypes([.nsFilenames, .nsURL, .string])

    let infoDict = InfoDictionary.shared
    let (version, build) = infoDict.version
    switch infoDict.buildType {
    case .release:
      versionLabel.stringValue = version
      infoButton.isHidden = true
    case .beta:
      versionLabel.stringValue = "\(version) (build \(build))"
    case .nightly:
      versionLabel.stringValue = "\(version)+g\(infoDict.shortCommitSHA ?? "")"
    case .debug:
      versionLabel.stringValue = "\(version)+g\(infoDict.shortCommitSHA ?? "")"
    }

    recentFilesTableView.delegate = self
    recentFilesTableView.dataSource = self
    recentFilesTableView.action = #selector(self.onTableClicked)
    libraryTableView.delegate = self
    libraryTableView.dataSource = self
    libraryTableView.action = #selector(self.onLibraryClicked)
    setMaterial(Preference.enum(for: .themeMaterial))
    observedPrefKeys.forEach { key in
      UserDefaults.standard.addObserver(self, forKeyPath: key.rawValue, options: .new, context: nil)
    }
    reloadData()
  }

  @objc private func showBetaInfoPopover(_ sender: NSButton) {
    let width = CGFloat(240)
    let labels = [
      "announcement",
      "want_to_rollback",
      "rollback",
      "found_bug",
      "bug_report"
    ].enumerated().map { (index, key) in
      let label = ui.label(key, wrapping: true, canCompress: false)
      label.size(width: width)
      if index == 0 {
        label.textColor = .secondaryLabelColor
        label.font = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
      } else {
        label.font = if index % 2 == 1 {
          NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
        } else {
          NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        }
      }
      label.setHTMLValue(ui.localized(key))
      return label
    }
    let view = NSView()
    let stackView = ui.vStack(spacing: 10, labels)
    view.addSubview(stackView)
    stackView.padding(.all(20))
    let popover = NSPopover()
    popover.behavior = .transient
    popover.contentViewController = NSViewController()
    popover.contentViewController?.view = view
    popover.contentSize = NSSize(width: width + 20 * 2, height: 200)
    popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
  }

  private func makeRecentDocumentsList() -> [URL] {
    // Need to call resolvingSymlinksInPath() on both sides, because it changes "/private/var" to "/var" as a special case,
    // even though "/var" points to "/private/var" (i.e. it changes it the opposite direction from what is expected).
    // This is probably a kludge on Apple's part to avoid breaking legacy FreeBSD code.
    NSDocumentController.shared.recentDocumentURLs.filter { $0.resolvingSymlinksInPath() != lastPlaybackURL?.resolvingSymlinksInPath() }
  }

  private func setMaterial(_ theme: Preference.Theme?) {
    guard let window, let theme else { return }

    window.appearance = NSAppearance(iinaTheme: theme)

    let gradientLayer = CAGradientLayer()
    gradientLayer.colors = window.effectiveAppearance.isDark ?
    [NSColor.black.withAlphaComponent(0.4).cgColor, NSColor.black.withAlphaComponent(0.1).cgColor] :
      [NSColor.black.withAlphaComponent(0.1).cgColor, NSColor.black.withAlphaComponent(0).cgColor]
    overlayView.wantsLayer = true
    overlayView.layer = gradientLayer

    lastFileContainerView.updateBackground()
  }

  @objc func onTableClicked() {
    openRecentItemFromTable(recentFilesTableView.clickedRow)
  }

  private func openRecentItemFromTable(_ rowIndex: Int) {
    if let url = recentDocuments[at: rowIndex] {
      player.openURL(url)
    }
  }

  func loadLastPlaybackInfo() {
    guard loaded else { return }
    if Preference.bool(for: .recordRecentFiles),
      Preference.bool(for: .resumeLastPosition),
      let lastFile = Preference.url(for: .iinaLastPlayedFilePath),
      FileManager.default.fileExists(atPath: lastFile.path) {
      // if last file exists
      lastPlaybackURL = lastFile
      lastFileContainerView.isHidden = false
      lastFileIcon.image = .sf("clock.arrow.trianglehead.counterclockwise.rotate.90", "clock")
      lastFileNameLabel.stringValue = lastFile.lastPathComponent
      let lastPosition = Preference.double(for: .iinaLastPlayedFilePosition)
      lastPositionLabel.stringValue = VideoTime(lastPosition).stringRepresentation
      libraryHeaderTopConstraint.constant = 42 + 18
    } else {
      lastPlaybackURL = nil
      lastFileContainerView.isHidden = true
      libraryHeaderTopConstraint.constant = 42
    }
  }

  func reloadData() {
    guard loaded else { return }
    loadLastPlaybackInfo()
    recentDocuments = makeRecentDocumentsList()
    recentFilesTableView.reloadData()
    scanLibrary()

    if Logger.isEmitting(.verbose) {
      let last = lastPlaybackURL.flatMap { $0.resolvingSymlinksInPath().path } ?? "<none>"
      Logger.log("InitialWindow.reloadData(): LastPlaybackURL: \(last)", level: .verbose)

      for (index, url) in NSDocumentController.shared.recentDocumentURLs.enumerated() {
        Logger.log("InitialWindow.reloadData(): RecentDocuments_Unfiltered[\(index)]: \(url.resolvingSymlinksInPath().path)", level: .verbose)
      }

      for (index, url) in recentDocuments.enumerated() {
        Logger.log("InitialWindow.reloadData(): Loaded RecentDocuments[\(index)]: \(url.resolvingSymlinksInPath().path)", level: .verbose)
      }
    }
    
    if lastFileContainerView.isHidden && recentFilesTableView.numberOfRows > 0 {
      recentFilesTableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    }
  }

  // MARK: - 视频库（君山影音）

  private func scanLibrary() {
    let folders = UserDefaults.standard.stringArray(forKey: Self.libraryFoldersKey) ?? ["/Volumes/外接硬盘/万能视频下载器"]
    libraryScanToken += 1
    let token = libraryScanToken
    libraryCountLabel.stringValue = "正在扫描…"
    libraryScanQueue.async { [weak self] in
      let fm = FileManager.default
      var found: [(url: URL, size: Int64, date: Date)] = []
      for folder in folders {
        let baseURL = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
        guard let enumerator = fm.enumerator(at: baseURL,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
        for case let url as URL in enumerator {
          guard Self.videoFileExtensions.contains(url.pathExtension.lowercased()) else { continue }
          let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
          found.append((url,
                        Int64(values?.fileSize ?? 0),
                        values?.contentModificationDate ?? .distantPast))
        }
      }
      found.sort { $0.date > $1.date }
      DispatchQueue.main.async {
        guard let self, token == self.libraryScanToken, self.loaded else { return }
        self.libraryVideos = found
        self.libraryCountLabel.stringValue = "\(found.count) 个视频"
        self.libraryHintLabel.isHidden = !found.isEmpty
        self.libraryTableView.reloadData()
      }
    }
  }

  @objc private func chooseLibraryFolder(_ sender: NSButton) {
    guard let win = window else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = true
    panel.message = "选择包含视频的文件夹"
    panel.beginSheetModal(for: win) { [weak self] response in
      guard response == .OK, let self, !panel.urls.isEmpty else { return }
      UserDefaults.standard.set(panel.urls.map { $0.path }, forKey: Self.libraryFoldersKey)
      self.scanLibrary()
    }
  }

  @objc private func refreshLibrary(_ sender: NSButton) {
    scanLibrary()
  }

  @objc private func onLibraryClicked() {
    openLibraryItem(libraryTableView.clickedRow)
  }

  private func openLibraryItem(_ rowIndex: Int) {
    guard rowIndex >= 0, rowIndex < libraryVideos.count else { return }
    let selected = libraryVideos[rowIndex].url
    // 君山影音：只播放用户点击的视频。
    // 注意：不能用 openURLs(批量)，它内部会 Set 去重+按文件名排序，导致播放了别的视频。
    player.openURL(selected)
    // 把同文件夹其它视频追加到播放列表末尾，让「下一部/上一部」可以切换。
    // 延迟到下一个 runloop，确保当前视频已加载进播放列表后再追加。
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      let folder = selected.deletingLastPathComponent()
      let others = self.libraryVideos.map { $0.url }.filter {
        $0 != selected && $0.deletingLastPathComponent() == folder
      }
      for url in others {
        self.player.appendToPlaylist(url.path, silent: true)
      }
    }
  }
}

extension InitialWindowController: NSTableViewDelegate, NSTableViewDataSource {

  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    // uses custom highlight for table row
    return GrayHighlightRowView()
  }

  func numberOfRows(in tableView: NSTableView) -> Int {
    if tableView === libraryTableView { return libraryVideos.count }
    return recentDocuments.count
  }

  /// 君山影音：异步生成视频封面缩略图。
  /// 优先用 AVAssetImageGenerator 直接从视频抓帧（对 4K/大文件可靠），失败再退回 QuickLook。
  private func requestLibraryThumbnail(for url: URL, row: Int) {
    guard !libraryThumbnailRequested.contains(url) else { return }
    libraryThumbnailRequested.insert(url)

    let finish: (NSImage) -> Void = { [weak self] image in
      DispatchQueue.main.async {
        guard let self else { return }
        self.libraryThumbnails[url] = image
        if let rowIndex = self.libraryVideos.firstIndex(where: { $0.url == url }) {
          self.libraryTableView.reloadData(forRowIndexes: IndexSet(integer: rowIndex),
                                           columnIndexes: IndexSet(integer: 0))
        }
      }
    }

    // 方案1：AVFoundation 直接抓帧（不依赖 QuickLook 插件，4K mp4 也能出封面）
    let asset = AVAsset(url: url)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 192, height: 120)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    // 取视频时长的 10% 处作为封面（避开片头黑屏）
    let duration = asset.duration
    let coverTime = CMTime(
      seconds: max(1.0, duration.seconds * 0.1),
      preferredTimescale: duration.timescale
    )
    generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: coverTime)]) { [weak self] _, cgImage, _, result, _ in
      guard result == .succeeded, let cgImage else {
        // 方案1失败 → 退回 QuickLook
        self?.requestQuickLookThumbnail(for: url, finish: finish)
        return
      }
      finish(NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
    }
  }

  /// QuickLook 备用方案
  private func requestQuickLookThumbnail(for url: URL, finish: @escaping (NSImage) -> Void) {
    let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 96, height: 60),
                                               scale: 2, representationTypes: .lowQualityThumbnail)
    QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumbnail, _ in
      guard let image = thumbnail?.nsImage else { return }
      finish(image)
    }
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
    let cell: NSTableCellView
    if tableView === libraryTableView {
      // 视频库行：图标 + 文件名 + 大小 + 修改日期
      let entry = libraryVideos[row]
      if let reusableCell = tableView.makeView(withIdentifier: .libraryFile, owner: self) as? NSTableCellView {
        cell = reusableCell
      } else {
        cell = NSTableCellView()
        cell.identifier = .libraryFile
        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 3
        icon.layer?.masksToBounds = true
        NSLayoutConstraint.activate([
          icon.widthAnchor.constraint(equalToConstant: 48),
          icon.heightAnchor.constraint(equalToConstant: 30)
        ])
        let label = NSTextField(labelWithString: "")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let sizeLabel = NSTextField(labelWithString: "")
        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.textColor = .secondaryLabelColor
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        sizeLabel.tag = 901
        let dateLabel = NSTextField(labelWithString: "")
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        dateLabel.textColor = .secondaryLabelColor
        dateLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        cell.imageView = icon
        cell.textField = label
        cell.addSubview(icon)
        cell.addSubview(label)
        cell.addSubview(sizeLabel)
        cell.addSubview(dateLabel)
        icon.padding(.leading(8))
        icon.center(.y)
        label.spacing(.leading(6), to: icon)
        label.center(.y)
        // 君山影音：标题右侧止于大小标签左侧，超长自动截断，不再盖住后面的信息
        label.trailingAnchor.constraint(lessThanOrEqualTo: sizeLabel.leadingAnchor, constant: -12).isActive = true
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sizeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        dateLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        dateLabel.padding(.trailing(10))
        dateLabel.center(.y)
        sizeLabel.spacing(.trailing(12), to: dateLabel)
        sizeLabel.center(.y)
      }
      // 君山影音：优先显示视频封面缩略图，没有则显示文件图标并异步生成
      if let thumb = libraryThumbnails[entry.url] {
        cell.imageView?.image = thumb
      } else {
        cell.imageView?.image = NSWorkspace.shared.icon(forFile: entry.url.path)
        requestLibraryThumbnail(for: entry.url, row: row)
      }
      cell.textField?.stringValue = entry.url.lastPathComponent
      let labels = cell.subviews.compactMap { $0 as? NSTextField }.filter { $0 !== cell.textField }
      if labels.count >= 2 {
        labels[0].stringValue = ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)
        labels[1].stringValue = Self.libraryDateFormatter.string(from: entry.date)
      }
      return cell
    }
    if let reusableCell = tableView.makeView(withIdentifier: .recentFile, owner: self) as? NSTableCellView {
      cell = reusableCell
    } else {
      cell = NSTableCellView()
      cell.identifier = .recentFile
      let icon = ui.image(nil, size: 16)
      icon.translatesAutoresizingMaskIntoConstraints = false
      let label = NSTextField(labelWithString: "")
      label.translatesAutoresizingMaskIntoConstraints = false
      label.lineBreakMode = .byTruncatingMiddle
      label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      cell.imageView = icon
      cell.textField = label
      cell.addSubview(icon)
      cell.addSubview(label)
      icon.padding(.leading(8))
      icon.center(.y)
      label.spacing(.leading(6), to: icon)
      label.padding(.trailing(8))
      label.center(.y)
    }

    let url = recentDocuments[row]
    cell.imageView?.image = NSWorkspace.shared.icon(forFile: url.path)
    cell.textField?.stringValue = url.lastPathComponent
    return cell
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    if recentFilesTableView.selectedRow >= 0 {
      // remove "LastFile" button highlight
      lastFileContainerView.updateBackground(.clear)
    } else {
      // re-highlight "LastFile" button
      lastFileContainerView.updateBackground()
    }
  }

  override func keyDown(with event: NSEvent) {
    let keyChar = KeyCodeHelper.keyMap[event.keyCode]?.0
    switch keyChar {
      case "ENTER", "KP_ENTER":  // RETURN or (keypad ENTER)
        if libraryTableView.selectedRow >= 0 {
          // 君山影音：视频库中回车直接播放选中视频
          openLibraryItem(libraryTableView.selectedRow)
        } else if recentFilesTableView.selectedRow >= 0 {
          // If user selected a row in the table using the keyboard, use that
          openRecentItemFromTable(recentFilesTableView.selectedRow)
        } else if let lastURL = lastPlaybackURL {
          // If no row selected in table, most recent file button is selected. Use that if it exists
          player.openURL(lastURL)
        } else if recentFilesTableView.numberOfRows > 0 {
          // Most recent file no longer exists? Try to load next one
          openRecentItemFromTable(0)
        }
      case "DOWN":  // DOWN arrow
        if recentDocuments.count == 0 || (recentFilesTableView.selectedRow >= recentFilesTableView.numberOfRows - 1) {
          super.keyDown(with: event)  // invalid command: beep at user
        } else {
          // default: let recentFilesTableView handle it
          recentFilesTableView.keyDown(with: event)
        }
      case "UP":  // UP arrow
        if !lastFileContainerView.isHidden {   // recent file btn is displayed?
          if recentFilesTableView.selectedRow == -1 {  // ...and recent file btn already highlighted?
            super.keyDown(with: event)  // invalid command: beep at user
            return
          } else if recentFilesTableView.selectedRow == 0 {  // ... top row of table is highlighted?
            // yes: deselect all rows of table. This will fire selectionChanged which will highlight lastFileContainerView
            recentFilesTableView.selectRowIndexes(IndexSet(), byExtendingSelection: false)
            return
          }
        } else if recentFilesTableView.selectedRow == 0 || recentDocuments.isEmpty {
          super.keyDown(with: event)  // invalid command: beep at user
          return
        }
        // default: let recentFilesTableView handle it
        recentFilesTableView.keyDown(with: event)
      default:
        super.keyDown(with: event)
    }
  }
}


class InitialWindowContentView: NSView {

  var player: PlayerCore {
    return (window!.windowController as! InitialWindowController).player
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    return player.acceptFromPasteboard(sender)
  }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    return player.openFromPasteboard(sender, useGlobalOpenRouting: true)
  }

}


class InitialWindowViewActionButton: NSView {
  let normalBackground = NSColor.initialWindowLastFileBackground
  let hoverBackground = NSColor.initialWindowLastFileBackgroundHover
  let pressedBackground = NSColor.initialWindowLastFileBackgroundPressed

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    setup()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    setup()
  }

  private func setup() {
    self.wantsLayer = true
    self.layer?.cornerRadius = 8
    self.addTrackingArea(NSTrackingArea(rect: .zero,
      options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect], owner: self, userInfo: nil))
  }

  override func mouseEntered(with event: NSEvent) {
    updateBackground(hoverBackground)
  }

  override func mouseExited(with event: NSEvent) {
    updateBackground(normalBackground)
  }

  override func mouseDown(with event: NSEvent) {
    updateBackground(pressedBackground)
    if let lastFile = Preference.url(for: .iinaLastPlayedFilePath),
       let windowController = window?.windowController as? InitialWindowController {
      windowController.player.openURL(lastFile)
    }
  }

  override func mouseUp(with event: NSEvent) {
    updateBackground(hoverBackground)
  }

  func updateBackground(_ color: NSColor? = nil) {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      self.layer?.backgroundColor = (color ?? normalBackground).cgColor
    }
  }
}

//
//  AppKitControlPanelView.swift
//  DeskPet
//

import AppKit
import Combine
import UniformTypeIdentifiers

fileprivate func deskPetSymbolImage(
    systemName: String,
    fallbackName: NSImage.Name,
    accessibilityDescription: String
) -> NSImage? {
    if let image = NSImage(systemSymbolName: systemName, accessibilityDescription: accessibilityDescription) {
        image.isTemplate = true
        return image
    }
    let fallback = NSImage(named: fallbackName)
    fallback?.isTemplate = true
    return fallback
}

@MainActor
final class AppKitControlPanelView: NSView {
    private let appState: AppState
    private let topNavigationStack = NSStackView()
    private let navigationDivider = NSBox()
    private let tabView = NSTabView()
    private var cancellables = Set<AnyCancellable>()
    private let petSizeValueLabel = NSTextField(labelWithString: "")
    private let messageDurationValueLabel = NSTextField(labelWithString: "")
    private var pendingUploadURL: URL?
    private var pendingConvertedWebP: ConvertedWebPResult?
    private var pendingConvertedPetID: String?
    private var uploadProgressValue: Double = 0
    private var uploadProgressMessage: String = "等待上传"
    private var lastProgressRefreshTime: TimeInterval = 0
    private var isRebuildingTabs = false
    private var hasPendingRebuildRequest = false
    private var loadedTabIDs = Set<String>()
    private var navigationButtons: [String: ControlPanelTabButton] = [:]
    private var pendingInteractionScrollID: String?

    init(appState: AppState) {
        self.appState = appState
        super.init(frame: NSRect(x: 0, y: 0, width: 680, height: 700))
        setup()
        rebuildTabs()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        topNavigationStack.orientation = .horizontal
        topNavigationStack.alignment = .centerY
        topNavigationStack.distribution = .fillEqually
        topNavigationStack.spacing = 10
        topNavigationStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(topNavigationStack)

        navigationDivider.boxType = .separator
        navigationDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(navigationDivider)

        tabView.delegate = self
        tabView.tabViewType = .noTabsNoBorder
        tabView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabView)
        NSLayoutConstraint.activate([
            topNavigationStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            topNavigationStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            topNavigationStack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            topNavigationStack.heightAnchor.constraint(equalToConstant: 82),

            navigationDivider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            navigationDivider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            navigationDivider.topAnchor.constraint(equalTo: topNavigationStack.bottomAnchor, constant: 10),

            tabView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            tabView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            tabView.topAnchor.constraint(equalTo: navigationDivider.bottomAnchor, constant: 10),
            tabView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
        ])
        appState.$availableUpdate
            .dropFirst()
            .sink { [weak self] _ in
                self?.rebuildTabs()
            }
            .store(in: &cancellables)
        rebuildNavigationButtons()
    }

    private func rebuildTabs() {
        guard !isRebuildingTabs else {
            hasPendingRebuildRequest = true
            return
        }
        isRebuildingTabs = true
        let selectedIdentifier = tabView.selectedTabViewItem?.identifier as? String ?? ControlPanelSection.assets.rawValue
        loadedTabIDs.removeAll()
        tabView.tabViewItems.forEach(tabView.removeTabViewItem)

        addTab(id: ControlPanelSection.assets.rawValue, title: "素材管理")
        addTab(id: ControlPanelSection.interactions.rawValue, title: "交互设置")
        addTab(id: ControlPanelSection.healthGuardian.rawValue, title: "桌宠健康官")
        addTab(id: ControlPanelSection.appearance.rawValue, title: "外观设置")
        addTab(id: ControlPanelSection.settingsInfo.rawValue, title: "设置/信息")
        rebuildNavigationButtons()

        if let item = tabView.tabViewItems.first(where: { $0.identifier as? String == selectedIdentifier }) {
            tabView.selectTabViewItem(item)
            loadTab(item, force: true)
        } else if let item = tabView.tabViewItems.first(where: { $0.identifier as? String == ControlPanelSection.assets.rawValue }) {
            tabView.selectTabViewItem(item)
            loadTab(item, force: true)
        }
        isRebuildingTabs = false
        if hasPendingRebuildRequest {
            hasPendingRebuildRequest = false
            DispatchQueue.main.async { [weak self] in
                self?.rebuildTabs()
            }
        }
    }

    private func tabDefinitions() -> [(id: String, title: String, symbolName: String, showsUpdateDot: Bool)] {
        [
            (ControlPanelSection.assets.rawValue, "素材管理", "pawprint.fill", false),
            (ControlPanelSection.interactions.rawValue, "交互设置", "hand.tap.fill", false),
            (ControlPanelSection.healthGuardian.rawValue, "桌宠健康官", "heart.text.square.fill", false),
            (ControlPanelSection.appearance.rawValue, "外观设置", "eye.circle.fill", false),
            (ControlPanelSection.settingsInfo.rawValue, "设置/信息", "gear.badge", appState.availableUpdate != nil)
        ]
    }

    private func rebuildNavigationButtons() {
        topNavigationStack.arrangedSubviews.forEach {
            topNavigationStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        navigationButtons.removeAll()

        for definition in tabDefinitions() {
            let button = ControlPanelTabButton(
                title: definition.title,
                symbolName: definition.symbolName,
                identifierValue: definition.id
            )
            button.target = self
            button.action = #selector(selectTopNavigationTab(_:))
            button.setShowsUpdateDot(definition.showsUpdateDot)
            navigationButtons[definition.id] = button
            topNavigationStack.addArrangedSubview(button)
        }
        updateNavigationSelection()
    }

    private func updateNavigationSelection() {
        let selectedID = tabView.selectedTabViewItem?.identifier as? String
        for definition in tabDefinitions() {
            navigationButtons[definition.id]?.setSelected(definition.id == selectedID)
            navigationButtons[definition.id]?.setShowsUpdateDot(definition.showsUpdateDot)
        }
    }

    private func requestRebuildTabs() {
        DispatchQueue.main.async { [weak self] in
            self?.refreshContent()
        }
    }

    private func addTab(id: String, title: String) {
        let item = NSTabViewItem(identifier: id)
        item.label = id == ControlPanelSection.settingsInfo.rawValue && appState.availableUpdate != nil
            ? "\(title) 🔴"
            : title
        item.view = placeholderView(title: title)
        tabView.addTabViewItem(item)
    }

    func refreshContent() {
        if tabView.tabViewItems.isEmpty {
            rebuildTabs()
        } else {
            loadSelectedTab(force: true)
        }
    }

    func selectSection(_ section: ControlPanelSection) {
        guard let item = tabView.tabViewItems.first(where: { $0.identifier as? String == section.rawValue }) else {
            return
        }
        tabView.selectTabViewItem(item)
        loadTab(item, force: true)
        updateNavigationSelection()
    }

    private func loadSelectedTab(force: Bool = false) {
        guard let item = tabView.selectedTabViewItem,
              let id = item.identifier as? String else {
            return
        }
        loadTab(item, id: id, force: force)
    }

    private func loadTab(_ item: NSTabViewItem?, force: Bool = false) {
        guard let item,
              let id = item.identifier as? String else {
            return
        }
        loadTab(item, id: id, force: force)
    }

    private func loadTab(_ item: NSTabViewItem, id: String, force: Bool) {
        if !force, loadedTabIDs.contains(id) {
            return
        }
        item.view = view(forTabID: id)
        loadedTabIDs.insert(id)
    }

    @objc private func selectTopNavigationTab(_ sender: ControlPanelTabButton) {
        guard let item = tabView.tabViewItems.first(where: { $0.identifier as? String == sender.identifierValue }) else {
            return
        }
        tabView.selectTabViewItem(item)
        loadTab(item, force: true)
        updateNavigationSelection()
    }

    private func view(forTabID id: String) -> NSView {
        switch id {
        case ControlPanelSection.assets.rawValue:
            return assetView()
        case ControlPanelSection.interactions.rawValue:
            return interactionsView()
        case ControlPanelSection.healthGuardian.rawValue:
            return healthGuardianView()
        case ControlPanelSection.appearance.rawValue:
            return appearanceView()
        case ControlPanelSection.settingsInfo.rawValue:
            return settingsInfoView()
        default:
            return placeholderView(title: "加载中")
        }
    }

    private func placeholderView(title: String) -> NSView {
        let container = verticalContainer()
        container.addArrangedSubview(label(title, font: .systemFont(ofSize: 18, weight: .semibold)))
        container.addArrangedSubview(label("选择该页面后加载内容。"))
        container.addArrangedSubview(spacer())
        return container
    }

    private func assetView() -> NSView {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .width
        root.spacing = 12
        root.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.addArrangedSubview(label("素材管理", font: .systemFont(ofSize: 18, weight: .semibold)))
        headerRow.addArrangedSubview(spacer())
        headerRow.addArrangedSubview(NSButton(title: "上传webp视频", target: self, action: #selector(importWebPAssets)))
        headerRow.addArrangedSubview(NSButton(title: "上传Gif素材", target: self, action: #selector(importGIFAssets)))
        headerRow.addArrangedSubview(greenButton(title: "上传mov并抠除背景", action: #selector(importAssets)))
        root.addArrangedSubview(headerRow)

        root.addArrangedSubview(label("请上传不超过3秒的mov格式视频"))

        let uploadStatusBox = NSBox()
        uploadStatusBox.title = ""
        let uploadContent = NSStackView()
        uploadContent.orientation = .vertical
        uploadContent.alignment = .centerX
        uploadContent.spacing = 10
        uploadContent.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)

        let preview = PetMediaPlaybackView()
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.widthAnchor.constraint(equalToConstant: 160).isActive = true
        preview.heightAnchor.constraint(equalToConstant: 160).isActive = true
        if let pendingConvertedWebP {
            preview.load(url: pendingConvertedWebP.fileURL, fileExtension: pendingConvertedWebP.fileURL.pathExtension.lowercased())
        } else if let pendingUploadURL {
            let ext = pendingUploadURL.pathExtension.lowercased()
            if ext == "mov" {
                preview.showPlaceholder(label: "MOV")
            } else {
                preview.loadThumbnail(url: pendingUploadURL, fileExtension: ext)
            }
        } else {
            preview.showPlaceholder(label: "预览")
        }
        uploadContent.addArrangedSubview(preview)

        let uploadInfo = NSStackView()
        uploadInfo.orientation = .vertical
        uploadInfo.alignment = .centerX
        uploadInfo.spacing = 8
        uploadInfo.addArrangedSubview(label("上传mov", font: .systemFont(ofSize: 13, weight: .semibold)))
        let progressLabel = label(uploadProgressMessage)
        progressLabel.alignment = .center
        progressLabel.lineBreakMode = .byTruncatingMiddle
        uploadInfo.addArrangedSubview(progressLabel)
        let progressBar = NSProgressIndicator()
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.doubleValue = min(max(uploadProgressValue, 0), 1)
        progressBar.widthAnchor.constraint(equalToConstant: 190).isActive = true
        uploadInfo.addArrangedSubview(progressBar)
        if shouldShowAddButtonForPendingPreview() {
            let addButton = NSButton(title: "添加到宠物分组", target: self, action: #selector(addPendingConvertedAsset))
            uploadInfo.addArrangedSubview(addButton)
        }
        uploadContent.addArrangedSubview(uploadInfo)
        uploadStatusBox.contentView = uploadContent
        uploadStatusBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 230).isActive = true

        let uploadArea = NSStackView()
        uploadArea.orientation = .horizontal
        uploadArea.alignment = .top
        uploadArea.spacing = 12
        let helpView = assetUploadHelpView()
        helpView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        uploadStatusBox.setContentHuggingPriority(.required, for: .horizontal)
        uploadStatusBox.setContentCompressionResistancePriority(.required, for: .vertical)
        uploadArea.addArrangedSubview(helpView)
        uploadArea.addArrangedSubview(spacer())
        uploadArea.addArrangedSubview(uploadStatusBox)
        uploadStatusBox.heightAnchor.constraint(equalTo: helpView.heightAnchor).isActive = true
        root.addArrangedSubview(uploadArea)

        let petsRow = NSStackView()
        petsRow.orientation = .horizontal
        petsRow.alignment = .centerY
        petsRow.spacing = 8
        petsRow.addArrangedSubview(label("宠物分组", font: .systemFont(ofSize: 18, weight: .semibold)))
        for pet in appState.configuration.pets {
            let button = IdentifiedButton(
                title: appState.configuration.selectedPetID == pet.id ? "已选·\(pet.name)" : pet.name,
                identifierValue: pet.id,
                target: self,
                action: #selector(selectPet(_:))
            )
            button.isEnabled = true
            petsRow.addArrangedSubview(button)
        }
        petsRow.addArrangedSubview(spacer())
        petsRow.addArrangedSubview(greenButton(title: "添加宠物", action: #selector(addPet)))
        root.addArrangedSubview(petsRow)

        let list = verticalContainer()
        list.spacing = 10
        list.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

        let selectedPetID = appState.configuration.selectedPetID
        let visibleAssets = appState.configuration.assets.filter { $0.petID == selectedPetID }
        if visibleAssets.isEmpty {
            list.addArrangedSubview(label("该宠物下暂无素材，请上传素材。"))
        }

        for pairStart in stride(from: 0, to: visibleAssets.count, by: 2) {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .top
            row.distribution = .fillEqually
            row.spacing = 10
            row.translatesAutoresizingMaskIntoConstraints = false

            for offset in 0..<2 {
                let assetIndex = pairStart + offset
                if assetIndex < visibleAssets.count {
                    let card = AssetRowView(
                        asset: visibleAssets[assetIndex],
                        selectedAssetID: appState.configuration.selectedAssetID,
                        target: self
                    )
                    card.translatesAutoresizingMaskIntoConstraints = false
                    row.addArrangedSubview(card)
                } else {
                    row.addArrangedSubview(NSView())
                }
            }

            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }

        root.addArrangedSubview(scroll(list, drawsBackground: false))
        return root
    }

    private func interactionsView() -> NSView {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .width
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.addArrangedSubview(label("交互设置", font: .systemFont(ofSize: 18, weight: .semibold)))
        headerRow.addArrangedSubview(spacer())
        headerRow.addArrangedSubview(NSButton(title: "新增按钮", target: self, action: #selector(addInteraction)))
        root.addArrangedSubview(headerRow)

        let activeInteractionPetID = appState.configuration.selectedPetID
        let cycleSettings = appState.configuration.interactionCycleSettings(for: activeInteractionPetID)
        let cycleRow = NSStackView()
        cycleRow.orientation = .horizontal
        cycleRow.alignment = .centerY
        cycleRow.spacing = 12

        let cycleToggle = NSButton(checkboxWithTitle: "交互按钮自动轮播", target: self, action: #selector(toggleInteractionAutoCycle(_:)))
        cycleToggle.attributedTitle = NSAttributedString(
            string: "交互按钮自动轮播",
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor.systemBlue
            ]
        )
        cycleToggle.state = cycleSettings.autoCycleEnabled ? .on : .off
        cycleToggle.identifier = NSUserInterfaceItemIdentifier(activeInteractionPetID)
        cycleRow.addArrangedSubview(cycleToggle)

        let intervalPopup = IdentifiedPopUpButton(identifierValue: activeInteractionPetID, popupType: .cycleInterval)
        for option in interactionCycleIntervalOptions() {
            intervalPopup.addItem(withTitle: option.title)
            intervalPopup.lastItem?.representedObject = option.seconds
        }
        if let item = intervalPopup.itemArray.first(where: { ($0.representedObject as? Double) == cycleSettings.autoCycleInterval }) {
            intervalPopup.select(item)
        } else {
            intervalPopup.selectItem(at: 1)
        }
        intervalPopup.target = self
        intervalPopup.action = #selector(updateInteractionPopup(_:))
        intervalPopup.isEnabled = cycleSettings.autoCycleEnabled
        intervalPopup.widthAnchor.constraint(equalToConstant: 140).isActive = true

        cycleRow.addArrangedSubview(label("轮播间隔"))
        cycleRow.addArrangedSubview(intervalPopup)
        cycleRow.addArrangedSubview(spacer())
        root.addArrangedSubview(cycleRow)

        let petsRow = NSStackView()
        petsRow.orientation = .horizontal
        petsRow.alignment = .centerY
        petsRow.spacing = 8
        petsRow.addArrangedSubview(label("宠物分组", font: .systemFont(ofSize: 14, weight: .semibold)))
        for pet in appState.configuration.pets {
            let button = IdentifiedButton(
                title: activeInteractionPetID == pet.id ? "已选·\(pet.name)" : pet.name,
                identifierValue: pet.id,
                target: self,
                action: #selector(selectInteractionPet(_:))
            )
            petsRow.addArrangedSubview(button)
        }
        petsRow.addArrangedSubview(spacer())
        root.addArrangedSubview(petsRow)

        let formList = verticalContainer()
        formList.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        let visibleButtons = appState.configuration.interactionButtons(for: activeInteractionPetID)

        if visibleButtons.isEmpty {
            let empty = label("暂无交互动作，请点击右上角“新增按钮”创建。")
            empty.alignment = .left
            formList.addArrangedSubview(empty)
        }

        for button in visibleButtons {
            let box = NSBox()
            box.title = ""
            box.identifier = NSUserInterfaceItemIdentifier(button.id)
            let content = verticalContainer()
            content.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)

            let titleRow = NSStackView()
            titleRow.orientation = .horizontal
            titleRow.alignment = .centerY
            titleRow.spacing = 8
            let nameField = IdentifiedTextField(identifierValue: button.id, fieldType: .name, string: interactionTitle(for: button))
            nameField.font = .systemFont(ofSize: 17, weight: .semibold)
            nameField.textColor = .labelColor
            nameField.alignment = .left
            nameField.isBordered = false
            nameField.drawsBackground = false
            nameField.backgroundColor = .clear
            nameField.focusRingType = .none
            nameField.translatesAutoresizingMaskIntoConstraints = false
            nameField.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
            nameField.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            nameField.setContentCompressionResistancePriority(.required, for: .horizontal)
            nameField.target = self
            nameField.action = #selector(updateInteractionTextField(_:))
            titleRow.addArrangedSubview(nameField)
            titleRow.addArrangedSubview(spacer())
            let delete = IdentifiedButton(title: "删除", identifierValue: button.id, target: self, action: #selector(deleteInteraction(_:)))
            titleRow.addArrangedSubview(delete)
            content.addArrangedSubview(titleRow)

            let responseField = IdentifiedTextField(identifierValue: button.id, fieldType: .responses, string: button.responses.joined(separator: " / "))
            responseField.applyDeskPetRoundedInputAppearance()
            responseField.heightAnchor.constraint(equalToConstant: 26).isActive = true
            responseField.target = self
            responseField.action = #selector(updateInteractionTextField(_:))
            responseField.alignment = .left
            content.addArrangedSubview(formRow(title: "回应文案", content: responseField, hint: "用 / 分隔"))

            let promptAfterField = IdentifiedTextField(identifierValue: button.id, fieldType: .promptAfter, string: button.promptAfter)
            promptAfterField.applyDeskPetRoundedInputAppearance()
            promptAfterField.heightAnchor.constraint(equalToConstant: 26).isActive = true
            promptAfterField.target = self
            promptAfterField.action = #selector(updateInteractionTextField(_:))
            promptAfterField.alignment = .left
            content.addArrangedSubview(formRow(title: "反馈消息", content: promptAfterField, hint: "互动后显示"))

            let modeAndActionRow = NSStackView()
            modeAndActionRow.orientation = .horizontal
            modeAndActionRow.alignment = .centerY
            modeAndActionRow.spacing = 10

            let modeLabel = label("模式")
            modeLabel.alignment = .left
            let modePopup = IdentifiedPopUpButton(identifierValue: button.id, popupType: .mode)
            modePopup.addItems(withTitles: InteractionMode.allCases.map(\.title))
            modePopup.selectItem(at: InteractionMode.allCases.firstIndex(of: button.mode) ?? 0)
            modePopup.target = self
            modePopup.action = #selector(updateInteractionPopup(_:))
            modePopup.translatesAutoresizingMaskIntoConstraints = false
            modePopup.widthAnchor.constraint(equalToConstant: 120).isActive = true

            let actionLabel = label("动作素材")
            actionLabel.alignment = .left
            let actionPopup = IdentifiedPopUpButton(identifierValue: button.id, popupType: .actionAsset)
            let noSwitchItem = NSMenuItem(title: "不切换素材", action: nil, keyEquivalent: "")
            noSwitchItem.representedObject = ""
            actionPopup.menu?.addItem(noSwitchItem)
            let actionAssets = appState.configuration.assets
                .filter { $0.petID == button.petID }
                .sorted { lhs, rhs in
                    lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            for asset in actionAssets {
                let item = NSMenuItem(title: asset.name, action: nil, keyEquivalent: "")
                item.representedObject = asset.id
                actionPopup.menu?.addItem(item)
            }
            let uploadItem = NSMenuItem(title: "上传本地素材...", action: nil, keyEquivalent: "")
            uploadItem.representedObject = "__upload_local_asset__"
            actionPopup.menu?.addItem(uploadItem)
            if let selected = button.actionAssetID,
               let item = actionPopup.itemArray.first(where: { ($0.representedObject as? String) == selected }) {
                actionPopup.select(item)
            } else {
                actionPopup.selectItem(at: 0)
            }
            actionPopup.target = self
            actionPopup.action = #selector(updateInteractionPopup(_:))
            actionPopup.translatesAutoresizingMaskIntoConstraints = false
            actionPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
            actionPopup.setContentCompressionResistancePriority(.required, for: .horizontal)
            actionPopup.setContentHuggingPriority(.defaultHigh, for: .horizontal)

            modeAndActionRow.addArrangedSubview(modeLabel)
            modeAndActionRow.addArrangedSubview(modePopup)
            modeAndActionRow.addArrangedSubview(actionLabel)
            modeAndActionRow.addArrangedSubview(actionPopup)
            content.addArrangedSubview(
                formRow(
                    title: "　动作",
                    content: modeAndActionRow,
                    titleFont: .systemFont(ofSize: 13, weight: .semibold)
                )
            )

            let voiceRow = NSStackView()
            voiceRow.orientation = .horizontal
            voiceRow.alignment = .centerY
            voiceRow.spacing = 8
            let voicePopup = IdentifiedPopUpButton(identifierValue: button.id, popupType: .voice)
            voicePopup.addItem(withTitle: "不播放声音")
            voicePopup.lastItem?.representedObject = ""
            for voice in appState.availableVoices() {
                voicePopup.addItem(withTitle: voice.displayName)
                voicePopup.lastItem?.representedObject = voice.storedPath
            }
            if let selected = voicePopup.itemArray.first(where: { ($0.representedObject as? String) == button.voiceAfter }) {
                voicePopup.select(selected)
            } else {
                voicePopup.selectItem(at: 0)
            }
            voicePopup.translatesAutoresizingMaskIntoConstraints = false
            voicePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
            voicePopup.target = self
            voicePopup.action = #selector(updateInteractionPopup(_:))
            let uploadVoiceButton = IdentifiedButton(title: "上传语音", identifierValue: button.id, target: self, action: #selector(uploadInteractionVoice(_:)))
            voiceRow.addArrangedSubview(voicePopup)
            voiceRow.addArrangedSubview(uploadVoiceButton)
            voiceRow.addArrangedSubview(spacer())
            content.addArrangedSubview(formRow(title: "声音", content: voiceRow, hint: "支持 mp3/wav"))

            box.contentView = content
            box.setContentHuggingPriority(.defaultLow, for: .horizontal)
            box.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            formList.addArrangedSubview(box)
            box.translatesAutoresizingMaskIntoConstraints = false
            box.leadingAnchor.constraint(equalTo: formList.leadingAnchor).isActive = true
            box.trailingAnchor.constraint(equalTo: formList.trailingAnchor).isActive = true
        }

        let scrollView = scroll(formList)
        root.addArrangedSubview(scrollView)
        if let pendingInteractionScrollID {
            self.pendingInteractionScrollID = nil
            DispatchQueue.main.async { [weak self, weak scrollView] in
                guard let self,
                      let scrollView = scrollView as? NSScrollView,
                      let target = self.findView(in: formList, identifier: pendingInteractionScrollID) else {
                    return
                }
                target.scrollToVisible(target.bounds)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        }
        return root
    }

    private func idleMessagesView() -> NSView {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .width
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        root.addArrangedSubview(idleMessagesSection())
        return root
    }

    private func appearanceView() -> NSView {
        let view = verticalContainer()
        petSizeValueLabel.stringValue = "宠物尺寸：\(Int(appState.configuration.appearance.petSize)) px"
        view.addArrangedSubview(petSizeValueLabel)

        let sizeSlider = NSSlider(value: appState.configuration.appearance.petSize, minValue: 240, maxValue: 1200, target: self, action: #selector(updatePetSize(_:)))
        sizeSlider.isContinuous = true
        view.addArrangedSubview(sizeSlider)

        messageDurationValueLabel.stringValue = "气泡显示时长：\(String(format: "%.1f", appState.configuration.appearance.messageDisplayDuration)) 秒"
        view.addArrangedSubview(messageDurationValueLabel)
        let durationSlider = NSSlider(value: appState.configuration.appearance.messageDisplayDuration, minValue: 1, maxValue: 12, target: self, action: #selector(updateMessageDuration(_:)))
        durationSlider.isContinuous = true
        view.addArrangedSubview(durationSlider)

        let extraSpacing = NSView()
        extraSpacing.translatesAutoresizingMaskIntoConstraints = false
        extraSpacing.heightAnchor.constraint(equalToConstant: 12).isActive = true
        view.addArrangedSubview(extraSpacing)

        let divider = NSBox()
        divider.boxType = .separator
        view.addArrangedSubview(divider)
        view.addArrangedSubview(idleMessagesSection())

        return view
    }

    private func healthGuardianView() -> NSView {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .width
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 8
        headerRow.addArrangedSubview(label("锁屏健康设置", font: .systemFont(ofSize: 18, weight: .semibold)))
        headerRow.addArrangedSubview(spacer())
        root.addArrangedSubview(headerRow)
        let content = healthGuardianSection()
        root.addArrangedSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        content.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor).isActive = true
        content.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor).isActive = true
        root.addArrangedSubview(spacer())
        return root
    }

    private func healthGuardianSection() -> NSStackView {
        let settings = appState.configuration.appearance.healthGuardian
        let section = verticalContainer()
        section.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        section.spacing = 14

        let toggle = NSButton(checkboxWithTitle: "打开后桌面动画自动消失", target: self, action: #selector(toggleHealthGuardian(_:)))
        toggle.state = settings.isEnabled ? .on : .off
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        section.addArrangedSubview(formRow(title: "是否打开", content: toggle, addsTrailingSpacer: true))

        let appearanceDelayPopup = NSPopUpButton()
        for option in healthGuardianAppearanceDelayOptions() {
            appearanceDelayPopup.addItem(withTitle: option.title)
            appearanceDelayPopup.lastItem?.representedObject = option.seconds
        }
        if let item = appearanceDelayPopup.itemArray.first(where: { ($0.representedObject as? Double) == settings.appearanceDelay }) {
            appearanceDelayPopup.select(item)
        }
        appearanceDelayPopup.target = self
        appearanceDelayPopup.action = #selector(updateHealthGuardianAppearanceDelay(_:))
        appearanceDelayPopup.translatesAutoresizingMaskIntoConstraints = false
        appearanceDelayPopup.widthAnchor.constraint(equalToConstant: 140).isActive = true
        appearanceDelayPopup.setContentHuggingPriority(.required, for: .horizontal)
        appearanceDelayPopup.setContentCompressionResistancePriority(.required, for: .horizontal)
        section.addArrangedSubview(formRow(title: "桌宠出现倒计时", content: appearanceDelayPopup, addsTrailingSpacer: true))

        let guardianPetSizePopup = NSPopUpButton()
        for option in healthGuardianPetSizeOptions() {
            guardianPetSizePopup.addItem(withTitle: option.title)
            guardianPetSizePopup.lastItem?.representedObject = option.size
        }
        if let item = guardianPetSizePopup.itemArray.first(where: { ($0.representedObject as? Double) == settings.petSize }) {
            guardianPetSizePopup.select(item)
        }
        guardianPetSizePopup.target = self
        guardianPetSizePopup.action = #selector(updateHealthGuardianPetSize(_:))
        guardianPetSizePopup.translatesAutoresizingMaskIntoConstraints = false
        guardianPetSizePopup.widthAnchor.constraint(equalToConstant: 140).isActive = true
        guardianPetSizePopup.setContentHuggingPriority(.required, for: .horizontal)
        guardianPetSizePopup.setContentCompressionResistancePriority(.required, for: .horizontal)
        section.addArrangedSubview(formRow(title: "桌宠尺寸", content: guardianPetSizePopup, addsTrailingSpacer: true))

        let forcedRestPopup = NSPopUpButton()
        for option in healthGuardianForcedRestOptions() {
            forcedRestPopup.addItem(withTitle: option.title)
            forcedRestPopup.lastItem?.representedObject = option.seconds
        }
        if let item = forcedRestPopup.itemArray.first(where: { ($0.representedObject as? Double) == settings.forcedRestDuration }) {
            forcedRestPopup.select(item)
        }
        forcedRestPopup.target = self
        forcedRestPopup.action = #selector(updateHealthGuardianForcedRestDuration(_:))
        forcedRestPopup.translatesAutoresizingMaskIntoConstraints = false
        forcedRestPopup.widthAnchor.constraint(equalToConstant: 140).isActive = true
        forcedRestPopup.setContentHuggingPriority(.required, for: .horizontal)
        forcedRestPopup.setContentCompressionResistancePriority(.required, for: .horizontal)
        section.addArrangedSubview(formRow(title: "强制休息时间", content: forcedRestPopup, addsTrailingSpacer: true))

        let restReminderField = NSTextField(string: settings.restReminders.joined(separator: " / "))
        restReminderField.applyDeskPetRoundedInputAppearance()
        restReminderField.heightAnchor.constraint(equalToConstant: 26).isActive = true
        restReminderField.target = self
        restReminderField.action = #selector(updateHealthGuardianRestReminders(_:))
        restReminderField.alignment = .left
        restReminderField.cell?.sendsActionOnEndEditing = true
        section.addArrangedSubview(formRow(title: "休息提醒", content: restReminderField, hint: "用 / 分割"))

        let hint = wrappingLabel("提醒：倒计时结束，桌宠重新出现，并显示健康提醒和倒计时", font: .systemFont(ofSize: 12))
        hint.textColor = .secondaryLabelColor
        hint.alignment = .left
        section.addArrangedSubview(hint)
        return section
    }

    private func settingGroup(title: String, content: NSView) -> NSView {
        let group = NSStackView()
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 6

        let titleLabel = label(title, font: .systemFont(ofSize: 13, weight: .semibold))
        titleLabel.alignment = .left
        group.addArrangedSubview(titleLabel)

        content.translatesAutoresizingMaskIntoConstraints = false
        content.setContentHuggingPriority(.defaultLow, for: .horizontal)
        content.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        group.addArrangedSubview(content)
        return group
    }

    private func idleMessagesSection() -> NSView {
        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .width
        section.spacing = 8

        section.addArrangedSubview(header(title: "闲置消息", buttonTitle: "新增消息", action: #selector(addIdleMessage)))

        let petsRow = NSStackView()
        petsRow.orientation = .horizontal
        petsRow.alignment = .centerY
        petsRow.spacing = 8
        petsRow.addArrangedSubview(label("宠物分组", font: .systemFont(ofSize: 14, weight: .semibold)))
        let activeIdlePetID = appState.configuration.selectedPetID
        for pet in appState.configuration.pets {
            let button = IdentifiedButton(
                title: activeIdlePetID == pet.id ? "已选·\(pet.name)" : pet.name,
                identifierValue: pet.id,
                target: self,
                action: #selector(selectIdlePet(_:))
            )
            petsRow.addArrangedSubview(button)
        }
        petsRow.addArrangedSubview(spacer())
        section.addArrangedSubview(petsRow)

        let list = verticalContainer()
        list.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        let selectedPetID = activeIdlePetID
        let visibleMessages = appState.configuration.idleMessages.filter { $0.petID == selectedPetID }

        if visibleMessages.isEmpty {
            list.addArrangedSubview(label("暂无闲置消息，请点击“新增消息”。"))
        }

        for message in visibleMessages {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 8
            row.addArrangedSubview(label(message.text))
            row.addArrangedSubview(spacer())

            let toggle = IdentifiedButton(title: message.enabled ? "停用" : "启用", identifierValue: message.id, target: self, action: #selector(toggleIdleMessage(_:)))
            row.addArrangedSubview(toggle)

            let delete = IdentifiedButton(title: "删除", identifierValue: message.id, target: self, action: #selector(deleteIdleMessage(_:)))
            row.addArrangedSubview(delete)
            list.addArrangedSubview(row)
        }

        section.addArrangedSubview(scroll(list, drawsBackground: false))
        return section
    }

    private func header(title: String, buttonTitle: String, action: Selector) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.addArrangedSubview(label(title, font: .systemFont(ofSize: 18, weight: .semibold)))
        row.addArrangedSubview(spacer())
        row.addArrangedSubview(NSButton(title: buttonTitle, target: self, action: action))
        return row
    }

    private func formRow(
        title: String,
        content: NSView,
        hint: String? = nil,
        titleFont: NSFont = .systemFont(ofSize: 13),
        addsTrailingSpacer: Bool = false
    ) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.distribution = .fill
        row.spacing = 10

        let titleLabel = label(hint == nil ? title : "\(title)（\(hint!)）")
        titleLabel.font = titleFont
        titleLabel.alignment = .left
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.widthAnchor.constraint(equalToConstant: 160).isActive = true

        content.translatesAutoresizingMaskIntoConstraints = false
        content.setContentHuggingPriority(.defaultLow, for: .horizontal)
        content.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        row.addArrangedSubview(titleLabel)
        row.addArrangedSubview(content)
        if addsTrailingSpacer {
            row.addArrangedSubview(spacer())
        }
        return row
    }

    private func interactionTitle(for button: InteractionButtonConfig) -> String {
        let emoji = button.emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = button.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !emoji.isEmpty, name.hasPrefix(emoji) || name.hasPrefix(String(emoji.prefix(1))) {
            return name
        }
        return emoji.isEmpty ? name : "\(emoji) \(name)"
    }

    private func interactionCycleIntervalOptions() -> [(title: String, seconds: Double)] {
        [
            ("15秒", 15),
            ("30秒", 30),
            ("60秒", 60),
            ("2分钟", 120),
            ("3分钟", 180),
            ("5分钟", 300),
            ("10分钟", 600),
            ("15分钟", 900),
            ("30分钟", 1800)
        ]
    }

    private func healthGuardianAppearanceDelayOptions() -> [(title: String, seconds: Double)] {
        [
            ("5分钟", 5 * 60),
            ("10分钟", 10 * 60),
            ("15分钟", 15 * 60),
            ("30分钟", 30 * 60),
            ("60分钟", 60 * 60),
            ("90分钟", 90 * 60),
            ("120分钟", 120 * 60),
            ("150分钟", 150 * 60),
            ("180分钟", 180 * 60)
        ]
    }

    private func healthGuardianForcedRestOptions() -> [(title: String, seconds: Double)] {
        [
            ("1分钟", 60),
            ("2分钟", 120),
            ("3分钟", 180),
            ("5分钟", 300),
            ("10分钟", 600),
            ("15分钟", 900),
            ("30分钟", 1800)
        ]
    }

    private func healthGuardianPetSizeOptions() -> [(title: String, size: Double)] {
        [
            ("400px", 400),
            ("600px", 600),
            ("800px", 800),
            ("1000px", 1000),
            ("1200px", 1200)
        ]
    }

    private func assetUploadHelpView() -> NSView {
        let box = NSBox()
        box.title = ""
        box.boxType = .custom
        box.borderColor = NSColor.separatorColor
        box.borderWidth = 1
        box.cornerRadius = 10
        box.contentViewMargins = NSSize(width: 12, height: 12)

        let content = verticalContainer()
        content.alignment = .leading
        content.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        content.spacing = 6

        let title = label("mov视频准备帮助", font: .systemFont(ofSize: 18, weight: .semibold))
        title.textColor = .systemBlue
        title.alignment = .left
        title.setContentHuggingPriority(.required, for: .horizontal)
        content.addArrangedSubview(title)

        let helpLines: [(String, NSFont)] = [
            ("1、mov视频拍摄或AI生成", .systemFont(ofSize: 12, weight: .semibold)),
            ("1）iPhone拍摄优先纯色或简单背景，方便抠除背景；", .systemFont(ofSize: 12)),
            ("2）通过1-2张宠物照片，AI生成多个<=3秒视频；", .systemFont(ofSize: 12)),
            ("🐱 设置中获取开发者联系方式支持定制 🐶", .systemFont(ofSize: 12)),
            ("2、使用剪映智能抠除视频背景", .systemFont(ofSize: 12, weight: .semibold)),
            ("1）导入视频到剪映，剪辑每个动作视频<=3秒", .systemFont(ofSize: 12)),
            ("2）抠像--智能抠像，抠的不准可通过自定义抠像弥补", .systemFont(ofSize: 12)),
            ("3）抠像描边--单层描边，白色，宽度4-8，适当透明度", .systemFont(ofSize: 12)),
            ("4）导出--mov--视频编码/Apple ProRes4444--保存", .systemFont(ofSize: 12)),
            ("3、“上传mov并抠除背景”，耐心等待转换、添加", .systemFont(ofSize: 12, weight: .semibold))
        ]

        for (text, font) in helpLines {
            content.addArrangedSubview(wrappingLabel(text, font: font))
        }

        box.contentView = content
        return box
    }

    private func settingsInfoView() -> NSView {
        let root = NSView()
        root.autoresizingMask = [.width, .height]
        let content = verticalContainer()
        content.alignment = .width
        content.spacing = 12
        content.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(content)

        let title = label("设置/信息", font: .systemFont(ofSize: 18, weight: .semibold))
        title.alignment = .left
        content.addArrangedSubview(title)
        let menuGroup = settingsMenuGroupView()
        menuGroup.translatesAutoresizingMaskIntoConstraints = false
        menuGroup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        menuGroup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        content.addArrangedSubview(menuGroup)
        menuGroup.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        let versionStack = NSStackView()
        versionStack.orientation = .vertical
        versionStack.alignment = .centerX
        versionStack.spacing = 8
        content.addArrangedSubview(versionStack)

        let version = label(appVersionDisplayText(), font: .systemFont(ofSize: 12, weight: .regular))
        version.textColor = .secondaryLabelColor
        version.alignment = .center
        versionStack.addArrangedSubview(version)

        if let update = appState.availableUpdate {
            let updateButton = greenButton(title: "升级到 \(update.displayVersion)", action: #selector(openAvailableUpdate))
            updateButton.toolTip = update.releaseNotes
            versionStack.addArrangedSubview(updateButton)
        }

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            content.topAnchor.constraint(equalTo: root.topAnchor),
            content.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor)
        ])

        return root
    }

    private func appVersionDisplayText() -> String {
        let info = Bundle.main.infoDictionary
        let marketingVersion = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let buildVersion = info?["CFBundleVersion"] as? String ?? "1"
#if DIRECT_DMG
        return "软件版本：DeskPet-DirectDMG-\(marketingVersion) (\(buildVersion))"
#else
        return "软件版本：DeskPet-\(marketingVersion) (\(buildVersion))"
#endif
    }

    @objc private func openAvailableUpdate() {
        guard let url = appState.availableUpdate?.downloadURL else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func settingsMenuGroupView() -> NSView {
        let group = NSView()
        group.wantsLayer = true
        group.layer?.backgroundColor = NSColor.controlBackgroundColor.withAlphaComponent(0.68).cgColor
        group.layer?.cornerRadius = 14

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        group.addSubview(stack)

        let menuItems: [(String, String, SettingsInfoAction)] = [
            ("square.and.arrow.up", "分享软件给喜欢宠物的朋友", .share),
            ("star.fill", "好评鼓励开发者", .rate),
            ("pawprint.fill", "联系开发者定制宠物", .contact),
            ("bell.badge.fill", "软件使用帮助和活动通知", .helpAndActivity),
            ("doc.text.fill", "用户支持协议", .supportAgreement),
            ("lock.shield.fill", "用户隐私协议", .privacyAgreement)
        ]

        for (index, item) in menuItems.enumerated() {
            let row = SettingsInfoRowView(
                symbolName: item.0,
                title: item.1,
                actionType: item.2,
                target: self,
                action: #selector(handleSettingsInfoAction(_:))
            )
            stack.addArrangedSubview(row)

            if index < menuItems.count - 1 {
                let separator = NSBox()
                separator.boxType = .separator
                stack.addArrangedSubview(separator)
            }
        }

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: group.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: group.trailingAnchor),
            stack.topAnchor.constraint(equalTo: group.topAnchor),
            stack.bottomAnchor.constraint(equalTo: group.bottomAnchor)
        ])

        return group
    }

    private func verticalContainer() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        return stack
    }

    private func scroll(_ content: NSView, drawsBackground: Bool = true) -> NSView {
        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = drawsBackground
        scrollView.borderType = .noBorder

        let documentView = FlippedDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.wantsLayer = true
        documentView.layer?.backgroundColor = NSColor.clear.cgColor
        content.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(content)
        scrollView.documentView = documentView

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            content.topAnchor.constraint(equalTo: documentView.topAnchor),
            content.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor)
        ])

        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return scrollView
    }

    private func label(_ text: String, font: NSFont = .systemFont(ofSize: 13)) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    private func wrappingLabel(_ text: String, font: NSFont = .systemFont(ofSize: 13)) -> NSTextField {
        let label = label(text, font: font)
        label.alignment = .left
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.setContentHuggingPriority(.required, for: .horizontal)
        return label
    }

    private func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return view
    }

    private func greenButton(title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.isBordered = true
        button.bezelColor = .systemGreen
        button.wantsLayer = true
        button.layer?.backgroundColor = NSColor.systemGreen.cgColor
        button.layer?.cornerRadius = 6
        button.contentTintColor = .white
        return button
    }

    @objc private func importAssets() {
        guard ensureDirectDMGUnlockedIfNeeded() else {
            return
        }

        guard let selectedPet = selectPetForUpload() else {
            return
        }

        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "请上传不超过3秒的mov格式视频，系统将转换为透明webp动画"
        panel.prompt = "上传素材"
        panel.allowedContentTypes = [.quickTimeMovie]
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            Task { @MainActor in
                guard let self else { return }
                for fileURL in panel.urls {
                    let isAccessing = fileURL.startAccessingSecurityScopedResource()
                    defer {
                        if isAccessing {
                            fileURL.stopAccessingSecurityScopedResource()
                        }
                    }

                    self.pendingUploadURL = fileURL
                    self.pendingConvertedWebP = nil
                    self.pendingConvertedPetID = nil
                    self.uploadProgressValue = 0.05
                    self.uploadProgressMessage = "准备上传：\(fileURL.lastPathComponent)"
                    self.requestRebuildTabs()

                    let converted = await self.appState.convertMOVToWebMOnly(from: fileURL) { [weak self] message, value in
                        guard let self else { return }
                        self.uploadProgressMessage = message
                        self.uploadProgressValue = value
                        self.refreshProgressUIIfNeeded(force: value >= 1.0)
                    }
                    if let converted {
                        self.pendingConvertedWebP = converted
                        self.pendingConvertedPetID = selectedPet.id
                        self.pendingUploadURL = converted.fileURL
                        self.uploadProgressMessage = "转换完成：\(converted.fileURL.lastPathComponent)，请点击“添加到宠物分组”"
                        self.uploadProgressValue = 1
                    } else {
                        if !self.uploadProgressMessage.hasPrefix("转换失败：") {
                            self.uploadProgressMessage = "转换失败：未生成可用素材"
                        }
                        self.uploadProgressValue = 0
                    }
                    self.requestRebuildTabs()
                }
                if self.pendingConvertedWebP == nil,
                   !self.uploadProgressMessage.hasPrefix("转换失败：") {
                    self.uploadProgressMessage = "全部处理完成"
                    self.uploadProgressValue = 1
                }
                self.requestRebuildTabs()
            }
        }
    }

    @objc private func handleSettingsInfoAction(_ sender: SettingsInfoRowView) {
        switch sender.actionType {
        case .share:
            let shareText = "DeskPet，让你的猫咪/狗狗等爱宠在电脑桌面随时与你互动，https://apps.apple.com/app/id6768172671"
            copyToPasteboard(shareText)
            showInfoAlert(title: "分享软件", message: shareText, buttons: ["已复制", "确定"])
        case .rate:
            openAppStoreReviewPage()
        case .contact:
            showContactDeveloperPanel()
        case .helpAndActivity:
            openURL("https://docs.qq.com/doc/DR2dZb2REaVJxR0VJ")
        case .supportAgreement:
            openURL("https://docs.qq.com/doc/DR1RSY01nUGFWRFB0")
        case .privacyAgreement:
            openURL("https://docs.qq.com/doc/DR1RZdVpQcW9pbFVR")
        }
    }

    private func showInfoAlert(title: String, message: String, buttons: [String] = ["确定"]) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        for button in buttons {
            alert.addButton(withTitle: button)
        }
        alert.runModal()
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func openAppStoreReviewPage() {
        if let appStoreURL = URL(string: "macappstore://itunes.apple.com/app/id6768172671?action=write-review") {
            NSWorkspace.shared.open(appStoreURL)
        } else if let webURL = URL(string: "https://apps.apple.com/app/id6768172671?action=write-review") {
            NSWorkspace.shared.open(webURL)
        }
    }

    private func openURL(_ string: String) {
        guard let url = URL(string: string) else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func showContactDeveloperPanel() {
        let alert = NSAlert()
        alert.messageText = "联系开发者定制宠物"
        alert.accessoryView = selectableContactTextView()
        alert.addButton(withTitle: "确定")
        alert.runModal()
    }

    private func selectableContactTextView() -> NSView {
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 74))
        textView.string = "微信：xiaomaidedamai\n邮箱：wangxiaoyue2026@hotmail.com"
        textView.font = .systemFont(ofSize: 13)
        textView.textColor = .labelColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.textContainerInset = NSSize(width: 0, height: 0)
        return textView
    }

    @objc private func importWebPAssets() {
        guard let selectedPet = selectPetForUpload() else {
            return
        }

        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "请选择 webp 视频素材"
        panel.prompt = "上传webp"
        panel.allowedContentTypes = [.webP]
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            Task { @MainActor in
                guard let self else { return }
                for fileURL in panel.urls {
                    self.pendingUploadURL = fileURL
                    self.pendingConvertedWebP = nil
                    self.pendingConvertedPetID = selectedPet.id
                    self.uploadProgressValue = 0.05
                    self.uploadProgressMessage = "准备上传：\(fileURL.lastPathComponent)"
                    self.requestRebuildTabs()

                    let result = await self.appState.importAsset(from: fileURL, petID: selectedPet.id) { [weak self] message, value in
                        guard let self else { return }
                        self.uploadProgressMessage = message
                        self.uploadProgressValue = value
                        self.refreshProgressUIIfNeeded(force: value >= 1.0)
                    }

                    if let result {
                        self.appState.selectPet(id: selectedPet.id)
                        self.appState.selectAsset(id: result.assetID)
                        self.pendingUploadURL = result.previewURL
                        self.uploadProgressMessage = "上传完成：\(fileURL.lastPathComponent)"
                        self.uploadProgressValue = 1.0
                    } else {
                        self.uploadProgressMessage = "上传失败：\(fileURL.lastPathComponent)"
                        self.uploadProgressValue = 0
                    }
                    self.requestRebuildTabs()
                }
                self.uploadProgressMessage = "全部处理完成"
                self.requestRebuildTabs()
            }
        }
    }

    @objc private func importGIFAssets() {
        guard let selectedPet = selectPetForUpload() else {
            return
        }

        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "请选择 GIF 动画素材"
        panel.prompt = "上传GIF"
        panel.allowedContentTypes = [.gif]
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            Task { @MainActor in
                guard let self else { return }
                for fileURL in panel.urls {
                    self.pendingUploadURL = fileURL
                    self.pendingConvertedWebP = nil
                    self.pendingConvertedPetID = selectedPet.id
                    self.uploadProgressValue = 0.05
                    self.uploadProgressMessage = "准备上传：\(fileURL.lastPathComponent)"
                    self.requestRebuildTabs()

                    let result = await self.appState.importAsset(from: fileURL, petID: selectedPet.id) { [weak self] message, value in
                        guard let self else { return }
                        self.uploadProgressMessage = message
                        self.uploadProgressValue = value
                        self.refreshProgressUIIfNeeded(force: value >= 1.0)
                    }

                    if let result {
                        self.appState.selectPet(id: selectedPet.id)
                        self.appState.selectAsset(id: result.assetID)
                        self.pendingUploadURL = result.previewURL
                        self.uploadProgressMessage = "上传完成：\(fileURL.lastPathComponent)"
                        self.uploadProgressValue = 1.0
                    } else {
                        self.uploadProgressMessage = "上传失败：\(fileURL.lastPathComponent)"
                        self.uploadProgressValue = 0
                    }
                    self.requestRebuildTabs()
                }
                self.uploadProgressMessage = "全部处理完成"
                self.requestRebuildTabs()
            }
        }
    }

    @objc private func addPendingConvertedAsset() {
        let pendingResult: ConvertedWebPResult
        if let pendingConvertedWebP {
            pendingResult = pendingConvertedWebP
        } else if let pendingUploadURL,
                  ["webp", "webm"].contains(pendingUploadURL.pathExtension.lowercased()),
                  FileManager.default.fileExists(atPath: pendingUploadURL.path) {
            pendingResult = ConvertedWebPResult(
                fileURL: pendingUploadURL,
                displayName: pendingUploadURL.deletingPathExtension().lastPathComponent
            )
        } else {
            uploadProgressMessage = "未检测到可添加的转换文件"
            uploadProgressValue = 0
            requestRebuildTabs()
            return
        }
        let targetPetID = pendingConvertedPetID ?? appState.configuration.selectedPetID
        guard let assetID = appState.addConvertedAssetToList(result: pendingResult, petID: targetPetID) else {
            uploadProgressMessage = "添加失败：转换文件不存在"
            uploadProgressValue = 0
            requestRebuildTabs()
            return
        }

        appState.selectPet(id: targetPetID)
        appState.selectAsset(id: assetID)
        pendingUploadURL = nil
        uploadProgressMessage = "等待上传"
        uploadProgressValue = 0
        self.pendingConvertedWebP = nil
        self.pendingConvertedPetID = nil
        requestRebuildTabs()
    }

    private func shouldShowAddButtonForPendingPreview() -> Bool {
        if pendingConvertedWebP != nil {
            return true
        }
        guard let pendingUploadURL else { return false }
        return ["webp", "webm"].contains(pendingUploadURL.pathExtension.lowercased())
    }

    private func refreshProgressUIIfNeeded(force: Bool) {
        // 防止上传/转换时高频重建整个 tab 树触发 AppKit 生命周期崩溃（PAC）
        // 这里仅记录节流时间，不在进度回调里触发全量重建。
        guard window != nil else { return }
        let now = Date().timeIntervalSince1970
        if force || now - lastProgressRefreshTime > 0.8 {
            lastProgressRefreshTime = now
        }
    }

    @objc private func addPet() {
        guard ensureDirectDMGUnlockedIfNeeded() else {
            return
        }

        let alert = NSAlert()
        alert.messageText = "添加宠物"
        alert.informativeText = "请输入宠物名称"
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.applyDeskPetEditableAppearance()
        field.stringValue = "新宠物"
        alert.accessoryView = field

        if alert.runModal() == .alertFirstButtonReturn {
            appState.addPet(name: field.stringValue)
            rebuildTabs()
        }
    }

    @objc private func selectPet(_ sender: IdentifiedButton) {
        selectGlobalPet(sender.identifierValue)
    }

    @objc private func selectIdlePet(_ sender: IdentifiedButton) {
        selectGlobalPet(sender.identifierValue)
    }

    @objc private func selectInteractionPet(_ sender: IdentifiedButton) {
        selectGlobalPet(sender.identifierValue)
    }

    private func selectGlobalPet(_ petID: String) {
        appState.selectPet(id: petID)
        rebuildTabs()
    }

    private func selectPetForUpload() -> PetProfile? {
        guard !appState.configuration.pets.isEmpty else {
            return nil
        }

        let alert = NSAlert()
        alert.messageText = "选择宠物"
        alert.informativeText = "上传素材归属哪个宠物？"
        alert.addButton(withTitle: "继续上传")
        alert.addButton(withTitle: "取消")

        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        for pet in appState.configuration.pets {
            popup.addItem(withTitle: pet.name)
            popup.lastItem?.representedObject = pet.id
        }
        if let idx = appState.configuration.pets.firstIndex(where: { $0.id == appState.configuration.selectedPetID }) {
            popup.selectItem(at: idx)
        }
        alert.accessoryView = popup

        guard alert.runModal() == .alertFirstButtonReturn,
              let selectedID = popup.selectedItem?.representedObject as? String else {
            return nil
        }
        return appState.configuration.pets.first(where: { $0.id == selectedID })
    }

    @objc func selectAsset(_ sender: IdentifiedButton) {
        guard appState.configuration.selectedAssetID != sender.identifierValue else {
            return
        }

        if let row = findAssetRow(assetID: sender.identifierValue) {
            row.setSwitching(true)
        }

        // Let the button state paint first so users immediately see feedback.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.appState.selectAsset(id: sender.identifierValue)
            self.refreshAssetRows()
        }
    }

    @objc func deleteAsset(_ sender: IdentifiedButton) {
        if let asset = appState.configuration.assets.first(where: { $0.id == sender.identifierValue }),
           asset.isDefaultGroupAsset {
            guard ensureDirectDMGUnlockedIfNeeded() else {
                return
            }
        }

        appState.deleteAsset(id: sender.identifierValue)
        rebuildTabs()
    }

    private func ensureDirectDMGUnlockedIfNeeded() -> Bool {
        #if DIRECT_DMG
        if appState.configuration.directDMGUnlocked {
            return true
        }

        return showDirectDMGRedeemDialog()
        #else
        return true
        #endif
    }

    #if DIRECT_DMG
    private func showDirectDMGRedeemDialog() -> Bool {
        while true {
            let alert = NSAlert()
            alert.messageText = "兑换码解锁"
            alert.informativeText = """
            该功能需要兑换码解锁。

            如何购买：
            添加微信：xiaomaidedamai
            付款成功发放兑换码，输入后完成兑换。
            """
            alert.addButton(withTitle: "兑换")
            alert.addButton(withTitle: "取消")
            alert.accessoryView = redeemCodeAccessoryView()

            guard let field = alert.accessoryView?.viewWithTag(81006) as? NSTextField else {
                return false
            }

            let response = alert.runModal()
            guard response == .alertFirstButtonReturn else {
                return false
            }

            do {
                let result = try DirectDMGRedeemCodeValidator().validate(
                    field.stringValue,
                    usedHashes: Set(appState.configuration.redeemedCodeHashes)
                )
                appState.updateConfiguration { config in
                    config.directDMGUnlocked = true
                    if !config.redeemedCodeHashes.contains(result.hash) {
                        config.redeemedCodeHashes.append(result.hash)
                    }
                }
                showInfoAlert(title: "兑换成功", message: "兑换成功")
                return true
            } catch {
                showInfoAlert(
                    title: "兑换失败",
                    message: "兑换失败，请输入准确兑换码。"
                )
            }
        }
    }

    private func redeemCodeAccessoryView() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.frame = NSRect(x: 0, y: 0, width: 360, height: 86)

        let title = label("请输入 6 位字符兑换码", font: .systemFont(ofSize: 13, weight: .semibold))
        stack.addArrangedSubview(title)

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 44))
        field.tag = 81006
        field.font = .monospacedSystemFont(ofSize: 24, weight: .semibold)
        field.alignment = .center
        field.placeholderString = "6位字符"
        field.maximumNumberOfLines = 1
        field.applyDeskPetEditableAppearance()
        field.heightAnchor.constraint(equalToConstant: 44).isActive = true
        field.widthAnchor.constraint(equalToConstant: 360).isActive = true
        stack.addArrangedSubview(field)

        return stack
    }
    #endif

    private func refreshAssetRows() {
        guard let assetsItem = tabView.tabViewItems.first(where: { $0.identifier as? String == "assets" }),
              let root = assetsItem.view else {
            return
        }

        refreshAssetRows(in: root, selectedAssetID: appState.configuration.selectedAssetID)
    }

    private func refreshAssetRows(in view: NSView, selectedAssetID: String) {
        if let row = view as? AssetRowView {
            row.updateSelection(selectedAssetID: selectedAssetID)
        }

        view.subviews.forEach { refreshAssetRows(in: $0, selectedAssetID: selectedAssetID) }
    }

    private func findAssetRow(assetID: String) -> AssetRowView? {
        guard let assetsItem = tabView.tabViewItems.first(where: { $0.identifier as? String == "assets" }),
              let root = assetsItem.view else {
            return nil
        }

        return findAssetRow(in: root, assetID: assetID)
    }

    private func findAssetRow(in view: NSView, assetID: String) -> AssetRowView? {
        if let row = view as? AssetRowView, row.assetID == assetID {
            return row
        }

        for subview in view.subviews {
            if let found = findAssetRow(in: subview, assetID: assetID) {
                return found
            }
        }
        return nil
    }

    private func findView(in view: NSView, identifier: String) -> NSView? {
        if view.identifier?.rawValue == identifier {
            return view
        }
        for subview in view.subviews {
            if let found = findView(in: subview, identifier: identifier) {
                return found
            }
        }
        return nil
    }

    @objc private func addInteraction() {
        let alert = NSAlert()
        alert.messageText = "新增交互"
        alert.icon = deskPetSymbolImage(systemName: "plus.circle", fallbackName: NSImage.addTemplateName, accessibilityDescription: "新增交互")
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")

        let accessory = NSStackView()
        accessory.orientation = .vertical
        accessory.alignment = .width
        accessory.spacing = 8
        accessory.frame = NSRect(x: 0, y: 0, width: 260, height: 64)

        let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        nameField.applyDeskPetEditableAppearance()
        nameField.placeholderString = "例如：摸摸"
        accessory.addArrangedSubview(nameField)

        let petPopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        for pet in appState.configuration.pets {
            petPopup.addItem(withTitle: pet.name)
            petPopup.lastItem?.representedObject = pet.id
        }
        let defaultPetID = appState.configuration.selectedPetID
        if let index = appState.configuration.pets.firstIndex(where: { $0.id == defaultPetID }) {
            petPopup.selectItem(at: index)
        }
        accessory.addArrangedSubview(petPopup)
        alert.accessoryView = accessory

        guard alert.runModal() == .alertFirstButtonReturn,
              let petID = petPopup.selectedItem?.representedObject as? String else {
            return
        }

        let interactionName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = interactionName.isEmpty ? "摸摸" : interactionName
        let newInteractionID = UUID().uuidString

        appState.updateConfiguration { config in
            let next = InteractionButtonConfig(
                id: newInteractionID,
                petID: petID,
                emoji: "",
                name: finalName,
                responses: ["喵"],
                mode: .textOnly,
                actionAssetID: nil,
                actionDuration: 4,
                promptBefore: "",
                promptAfter: "",
                voiceAfter: "",
                voiceAfterDisplayName: nil
            )
            config.interactionButtons.append(next)
        }
        pendingInteractionScrollID = newInteractionID
        rebuildTabs()
    }

    @objc private func deleteInteraction(_ sender: IdentifiedButton) {
        let id = sender.identifierValue
        appState.updateConfiguration { $0.interactionButtons.removeAll { $0.id == id } }
        rebuildTabs()
    }

    @objc private func uploadInteractionVoice(_ sender: IdentifiedButton) {
        window?.makeFirstResponder(nil)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType.mp3,
            UTType(filenameExtension: "wav")
        ].compactMap { $0 }
        panel.message = "请选择 mp3 或 wav 音频文件"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.appState.importInteractionVoice(interactionID: sender.identifierValue, from: url)
                self?.refreshContent()
            }
        }
    }

    @objc private func updateInteractionTextField(_ sender: IdentifiedTextField) {
        let trimmed = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        appState.updateConfiguration { config in
            guard let index = config.interactionButtons.firstIndex(where: { $0.id == sender.identifierValue }) else {
                return
            }

            switch sender.fieldType {
            case .name:
                config.interactionButtons[index].name = trimmed.isEmpty ? "互动" : trimmed
            case .responses:
                let values = trimmed
                    .split(separator: "/")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                config.interactionButtons[index].responses = values.isEmpty ? ["喵"] : values
            case .promptAfter:
                config.interactionButtons[index].promptAfter = trimmed
            case .voiceAfter:
                config.interactionButtons[index].voiceAfter = trimmed
                config.interactionButtons[index].voiceAfterDisplayName = trimmed.isEmpty ? nil : URL(fileURLWithPath: trimmed).lastPathComponent
            }
        }
    }

    @objc private func updateInteractionPopup(_ sender: IdentifiedPopUpButton) {
        window?.makeFirstResponder(nil)
        appState.updateConfiguration { config in
            switch sender.popupType {
            case .mode:
                guard let index = config.interactionButtons.firstIndex(where: { $0.id == sender.identifierValue }) else {
                    return
                }
                let selectedIndex = max(0, sender.indexOfSelectedItem)
                config.interactionButtons[index].mode = InteractionMode.allCases[selectedIndex]
            case .actionAsset:
                guard let index = config.interactionButtons.firstIndex(where: { $0.id == sender.identifierValue }) else {
                    return
                }
                let selectedAssetID = sender.selectedItem?.representedObject as? String
                if selectedAssetID == "__upload_local_asset__" {
                    return
                }
                let cleanedID = (selectedAssetID?.isEmpty == true) ? nil : selectedAssetID
                config.interactionButtons[index].actionAssetID = cleanedID
                config.interactionButtons[index].mode = cleanedID == nil ? .textOnly : .actionAsset
            case .voice:
                guard let index = config.interactionButtons.firstIndex(where: { $0.id == sender.identifierValue }) else {
                    return
                }
                let selected = sender.selectedItem?.representedObject as? String ?? ""
                config.interactionButtons[index].voiceAfter = selected
                if selected.isEmpty {
                    config.interactionButtons[index].voiceAfterDisplayName = nil
                } else {
                    config.interactionButtons[index].voiceAfterDisplayName = URL(fileURLWithPath: selected).lastPathComponent
                }
            case .cycleInterval:
                let seconds = sender.selectedItem?.representedObject as? Double ?? 30
                guard let index = config.interactionCycleSettings.firstIndex(where: { $0.petID == sender.identifierValue }) else {
                    return
                }
                config.interactionCycleSettings[index].autoCycleInterval = seconds
            }
        }

        if sender.popupType == .actionAsset,
           let selectedAssetID = sender.selectedItem?.representedObject as? String,
           selectedAssetID == "__upload_local_asset__" {
            uploadInteractionActionAsset(interactionID: sender.identifierValue)
            return
        }
        // 保存后刷新界面确保最后一个交互项也能正常显示选中状态
        requestRebuildTabs()
    }

    @objc private func toggleInteractionAutoCycle(_ sender: NSButton) {
        let petID = sender.identifier?.rawValue ?? appState.configuration.selectedPetID
        let enabled = sender.state == .on
        appState.updateConfiguration { config in
            guard let index = config.interactionCycleSettings.firstIndex(where: { $0.petID == petID }) else {
                return
            }
            config.interactionCycleSettings[index].autoCycleEnabled = enabled
        }
        refreshContent()
    }

    private func uploadInteractionActionAsset(interactionID: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.webP, .mpeg4Movie]
        panel.message = "请选择动作素材（webp/mp4）"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.appState.importActionAssetForInteraction(interactionID: interactionID, from: url)
                self?.rebuildTabs()
            }
        }
    }

    @objc private func addIdleMessage() {
        let alert = NSAlert()
        alert.messageText = "新增闲置消息"
        alert.informativeText = "请输入当前宠物分组的随机消息文本"
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.applyDeskPetEditableAppearance()
        field.placeholderString = "例如：记得喝水哦"
        alert.accessoryView = field

        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        appState.updateConfiguration {
            $0.idleMessages.append(
                IdleMessageConfig(
                    id: UUID().uuidString,
                    petID: $0.selectedPetID,
                    text: text,
                    enabled: true
                )
            )
        }
        rebuildTabs()
    }

    @objc private func toggleIdleMessage(_ sender: IdentifiedButton) {
        let id = sender.identifierValue
        appState.updateConfiguration { config in
            guard let index = config.idleMessages.firstIndex(where: { $0.id == id }) else { return }
            config.idleMessages[index].enabled.toggle()
        }
        rebuildTabs()
    }

    @objc private func deleteIdleMessage(_ sender: IdentifiedButton) {
        let id = sender.identifierValue
        appState.updateConfiguration { $0.idleMessages.removeAll { $0.id == id } }
        rebuildTabs()
    }

    @objc private func updatePetSize(_ sender: NSSlider) {
        petSizeValueLabel.stringValue = "宠物尺寸：\(Int(sender.doubleValue)) px"
        appState.updateConfiguration { $0.appearance.petSize = sender.doubleValue }
    }

    @objc private func updateMessageDuration(_ sender: NSSlider) {
        messageDurationValueLabel.stringValue = "气泡显示时长：\(String(format: "%.1f", sender.doubleValue)) 秒"
        appState.updateConfiguration { $0.appearance.messageDisplayDuration = sender.doubleValue }
    }

    @objc private func updateHealthGuardianTitle(_ sender: NSTextField) {
        let trimmed = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        appState.updateConfiguration {
            $0.appearance.healthGuardian.title = trimmed.isEmpty ? "桌宠健康官" : trimmed
        }
        refreshContent()
    }

    @objc private func toggleHealthGuardian(_ sender: NSButton) {
        let isEnabled = sender.state == .on
        appState.updateConfiguration {
            $0.appearance.healthGuardian.isEnabled = isEnabled
        }
        refreshContent()
    }

    @objc private func updateHealthGuardianAppearanceDelay(_ sender: NSPopUpButton) {
        let seconds = sender.selectedItem?.representedObject as? Double ?? (30 * 60)
        appState.updateConfiguration {
            $0.appearance.healthGuardian.appearanceDelay = seconds
        }
    }

    @objc private func updateHealthGuardianForcedRestDuration(_ sender: NSPopUpButton) {
        let seconds = sender.selectedItem?.representedObject as? Double ?? (3 * 60)
        appState.updateConfiguration {
            $0.appearance.healthGuardian.forcedRestDuration = seconds
        }
    }

    @objc private func updateHealthGuardianPetSize(_ sender: NSPopUpButton) {
        let size = sender.selectedItem?.representedObject as? Double ?? 800
        appState.updateConfiguration {
            $0.appearance.healthGuardian.petSize = size
        }
    }

    @objc private func updateHealthGuardianRestReminders(_ sender: NSTextField) {
        let values = sender.stringValue
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        appState.updateConfiguration {
            $0.appearance.healthGuardian.restReminders = values.isEmpty
                ? AppearanceSettings.HealthGuardianSettings.defaultRestReminders
                : values
        }
    }

}

extension AppKitControlPanelView: NSTabViewDelegate {
    func tabView(_ tabView: NSTabView, willSelect tabViewItem: NSTabViewItem?) {
        loadTab(tabViewItem, force: true)
    }

    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        loadTab(tabViewItem, force: true)
        updateNavigationSelection()
    }
}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool {
        true
    }
}

final class ControlPanelTabButton: NSButton {
    let identifierValue: String
    private let dotView = NSView()
    private let contentStack = NSStackView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var isSelectedTab = false
    private var isPointerInside = false

    init(title: String, symbolName: String, identifierValue: String) {
        self.identifierValue = identifierValue
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        bezelStyle = .regularSquare
        alignment = .center
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = false
        image = nil
        attributedTitle = NSAttributedString(string: "")

        contentStack.orientation = .vertical
        contentStack.alignment = .centerX
        contentStack.distribution = .gravityAreas
        contentStack.spacing = 6
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentStack)

        let config = NSImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
            .withSymbolConfiguration(config)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(iconView)

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(titleLabel)

        dotView.wantsLayer = true
        dotView.layer?.backgroundColor = NSColor.systemRed.cgColor
        dotView.layer?.cornerRadius = 4
        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.isHidden = true
        addSubview(dotView)
        NSLayoutConstraint.activate([
            contentStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            contentStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            contentStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8),
            contentStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),

            iconView.widthAnchor.constraint(equalToConstant: 19),
            iconView.heightAnchor.constraint(equalToConstant: 19),

            dotView.widthAnchor.constraint(equalToConstant: 8),
            dotView.heightAnchor.constraint(equalToConstant: 8),
            dotView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            dotView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
        ])

        setSelected(false)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 118, height: 64)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: bounds,
                options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                owner: self,
                userInfo: nil
            )
        )
    }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        updateAppearance()
    }

    func setSelected(_ selected: Bool) {
        isSelectedTab = selected
        updateAppearance()
    }

    private func updateAppearance() {
        let textColor: NSColor
        if isSelectedTab {
            textColor = .white
        } else if isPointerInside {
            textColor = .labelColor
        } else {
            textColor = .secondaryLabelColor
        }

        layer?.backgroundColor = isSelectedTab
            ? NSColor.systemBlue.cgColor
            : NSColor.clear.cgColor
        layer?.shadowColor = isSelectedTab ? NSColor.systemBlue.withAlphaComponent(0.22).cgColor : NSColor.clear.cgColor
        layer?.shadowOpacity = isSelectedTab ? 1 : 0
        layer?.shadowOffset = NSSize(width: 0, height: -2)
        layer?.shadowRadius = 10
        iconView.contentTintColor = textColor
        titleLabel.textColor = textColor
    }

    func setShowsUpdateDot(_ shows: Bool) {
        dotView.isHidden = !shows
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@MainActor
final class AssetRowView: NSView {
    private let asset: PetAsset
    private let mediaView = PetMediaPlaybackView()
    private let resolver = PetAssetResolver()
    private let switchButton: IdentifiedButton
    private let detailLabel = NSTextField(labelWithString: "")
    private var isSelected: Bool
    private var isSwitching = false
    private var mediaWidthConstraint: NSLayoutConstraint?
    private var mediaHeightConstraint: NSLayoutConstraint?

    var assetID: String {
        asset.id
    }

    init(asset: PetAsset, selectedAssetID: String, target: AppKitControlPanelView) {
        self.asset = asset
        self.isSelected = asset.id == selectedAssetID
        self.switchButton = IdentifiedButton(
            title: asset.id == selectedAssetID ? "已切换" : "切换",
            identifierValue: asset.id,
            target: target,
            action: #selector(AppKitControlPanelView.selectAsset(_:))
        )
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 78))
        setup(target: target)
        loadMedia()
        updateSelection(selectedAssetID: selectedAssetID)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 78)
    }

    private func setup(target: AppKitControlPanelView) {
        wantsLayer = true
        layer?.backgroundColor = isSelected
            ? NSColor.selectedControlColor.withAlphaComponent(0.14).cgColor
            : NSColor.controlBackgroundColor.withAlphaComponent(0.72).cgColor
        layer?.cornerRadius = 8

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.distribution = .fill
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            {
                let c = row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)
                c.priority = .defaultHigh
                return c
            }(),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
        ])

        mediaView.translatesAutoresizingMaskIntoConstraints = false
        let mediaWidth = mediaView.widthAnchor.constraint(equalToConstant: 58)
        mediaWidth.priority = .defaultHigh
        mediaWidth.isActive = true
        self.mediaWidthConstraint = mediaWidth
        let mediaHeight = mediaView.heightAnchor.constraint(equalToConstant: 58)
        mediaHeight.isActive = true
        self.mediaHeightConstraint = mediaHeight
        row.addArrangedSubview(mediaView)

        let info = NSStackView()
        info.orientation = .vertical
        info.spacing = 5
        info.alignment = .width
        info.setContentHuggingPriority(.defaultLow, for: .horizontal)
        info.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let title = NSTextField(labelWithString: "\(asset.kindLabel) \(asset.shortDisplayName)")
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        info.addArrangedSubview(title)

        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        info.addArrangedSubview(detailLabel)

        row.addArrangedSubview(info)

        let actions = NSStackView()
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 6
        actions.setContentHuggingPriority(.required, for: .horizontal)
        actions.setContentCompressionResistancePriority(.required, for: .horizontal)
        actions.addArrangedSubview(switchButton)
        let deleteButton = IdentifiedButton(title: "删除", identifierValue: asset.id, target: target, action: #selector(AppKitControlPanelView.deleteAsset(_:)))
        deleteButton.isEnabled = !asset.isBundled || asset.isDefaultGroupAsset
        actions.addArrangedSubview(deleteButton)
        row.addArrangedSubview(actions)
    }

    private func loadMedia() {
        mediaView.isHidden = false
        mediaWidthConstraint?.constant = 58
        mediaHeightConstraint?.constant = 58

        guard let url = resolver.url(for: asset) else {
            mediaView.showPlaceholder(label: "缺失")
            return
        }

        mediaView.loadThumbnail(url: url, fileExtension: asset.fileExtension)
    }

    func updateSelection(selectedAssetID: String) {
        let nextIsSelected = asset.id == selectedAssetID
        let selectionChanged = nextIsSelected != isSelected
        isSelected = nextIsSelected
        isSwitching = false

        applyButtonState()
        let previewText: String
        if asset.fileExtension == "webp" {
            previewText = "动画预览"
        } else if asset.fileExtension == "webm" {
            previewText = isSelected ? "当前播放" : "视频预览"
        } else {
            previewText = "视频预览"
        }
        detailLabel.stringValue = ".\(asset.displayExtension)  \(previewText)"
        layer?.backgroundColor = isSelected
            ? NSColor.selectedControlColor.withAlphaComponent(0.14).cgColor
            : NSColor.controlBackgroundColor.withAlphaComponent(0.72).cgColor

        guard selectionChanged else {
            return
        }

        loadMedia()
    }

    func setSwitching(_ switching: Bool) {
        isSwitching = switching
        applyButtonState()
    }

    private func applyButtonState() {
        if isSwitching {
            switchButton.title = "切换中..."
            switchButton.isEnabled = false
            return
        }

        switchButton.title = isSelected ? "已切换" : "切换"
        switchButton.isEnabled = !isSelected
    }

}

final class IdentifiedButton: NSButton {
    let identifierValue: String

    init(title: String, identifierValue: String, target: AnyObject?, action: Selector?) {
        self.identifierValue = identifierValue
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        bezelStyle = .rounded
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

enum SettingsInfoAction {
    case share
    case rate
    case contact
    case helpAndActivity
    case supportAgreement
    case privacyAgreement
}

final class CopyValueButton: NSButton {
    let value: String

    init(title: String, value: String, target: AnyObject?, action: Selector?) {
        self.value = value
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class SettingsInfoRowView: NSControl {
    let actionType: SettingsInfoAction

    init(symbolName: String, title: String, actionType: SettingsInfoAction, target: AnyObject?, action: Selector?) {
        self.actionType = actionType
        super.init(frame: .zero)
        self.target = target
        self.action = action
        setup(symbolName: symbolName, title: title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 58)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        sendAction(action, to: target)
    }

    private func setup(symbolName: String, title: String) {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        let icon = NSImageView()
        icon.image = deskPetSymbolImage(
            systemName: symbolName,
            fallbackName: NSImage.actionTemplateName,
            accessibilityDescription: title
        )
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 15, weight: .medium)
        titleLabel.textColor = actionType == .contact ? .systemBlue : .labelColor
        titleLabel.alignment = .left
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(titleLabel)

        let chevron = NSTextField(labelWithString: "›")
        chevron.font = .systemFont(ofSize: 28, weight: .regular)
        chevron.textColor = .tertiaryLabelColor
        chevron.alignment = .right
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        addSubview(chevron)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 28),
            icon.heightAnchor.constraint(equalToConstant: 28),

            titleLabel.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 14),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: chevron.leadingAnchor, constant: -12),

            chevron.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 18)
        ])
    }
}

enum InteractionTextFieldType {
    case name
    case responses
    case promptAfter
    case voiceAfter
}

final class IdentifiedTextField: NSTextField {
    let identifierValue: String
    let fieldType: InteractionTextFieldType

    init(identifierValue: String, fieldType: InteractionTextFieldType, string: String) {
        self.identifierValue = identifierValue
        self.fieldType = fieldType
        super.init(frame: .zero)
        self.stringValue = string
        self.applyDeskPetEditableAppearance()
        self.cell?.sendsActionOnEndEditing = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

enum InteractionPopupType {
    case mode
    case actionAsset
    case voice
    case cycleInterval
}

final class IdentifiedPopUpButton: NSPopUpButton {
    let identifierValue: String
    let popupType: InteractionPopupType

    init(identifierValue: String, popupType: InteractionPopupType) {
        self.identifierValue = identifierValue
        self.popupType = popupType
        super.init(frame: .zero, pullsDown: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private extension PetAsset {
    var isDefaultGroupAsset: Bool {
        petID == "默认"
            || relativePath.contains("Pets/Local/默认/")
            || relativePath.contains("/默认/")
            || relativePath.contains("DefaultPets/默认/")
    }

    var kindLabel: String {
        switch kind {
        case .image:
            "图"
        case .video:
            "影"
        case .animation:
            "动"
        }
    }

    var shortDisplayName: String {
        let baseName = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
        let cleanedName = baseName.isEmpty
            ? URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
            : baseName
        let characters = Array(cleanedName)
        guard characters.count > 12 else {
            return cleanedName
        }
        return String(characters.prefix(12))
    }
}

fileprivate final class VerticallyCenteredTextFieldCell: NSTextFieldCell {
    var horizontalPadding: CGFloat = 0

    private func paddedRect(for bounds: NSRect) -> NSRect {
        bounds.insetBy(dx: horizontalPadding, dy: 0)
    }

    private func verticallyCenteredRect(for bounds: NSRect) -> NSRect {
        let paddedBounds = paddedRect(for: bounds)
        var rect = super.drawingRect(forBounds: paddedBounds)
        let textHeight = cellSize(forBounds: paddedBounds).height
        rect.origin.y = paddedBounds.origin.y + max(0, (paddedBounds.height - textHeight) / 2)
        rect.size.height = min(bounds.height, textHeight)
        return rect
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        verticallyCenteredRect(for: rect)
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: verticallyCenteredRect(for: rect), in: controlView, editor: textObj, delegate: delegate, event: event)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: verticallyCenteredRect(for: rect), in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
    }
}

fileprivate extension NSTextField {
    func applyDeskPetEditableAppearance() {
        textColor = .labelColor
        placeholderAttributedString = placeholderString.map {
            NSAttributedString(
                string: $0,
                attributes: [.foregroundColor: NSColor.placeholderTextColor]
            )
        }
        backgroundColor = .textBackgroundColor
        drawsBackground = true
        isBordered = true
        bezelStyle = .roundedBezel
        focusRingType = .default
    }

    func applyDeskPetRoundedInputAppearance() {
        let currentString = stringValue
        let currentPlaceholder = placeholderString
        let currentFont = font
        let currentAlignment = alignment
        let centeredCell = VerticallyCenteredTextFieldCell(textCell: currentString)
        centeredCell.font = currentFont
        centeredCell.alignment = currentAlignment
        centeredCell.horizontalPadding = 8
        centeredCell.sendsActionOnEndEditing = true
        centeredCell.isEditable = true
        centeredCell.isSelectable = true
        cell = centeredCell
        stringValue = currentString
        placeholderString = currentPlaceholder
        textColor = .labelColor
        placeholderAttributedString = placeholderString.map {
            NSAttributedString(
                string: $0,
                attributes: [.foregroundColor: NSColor.placeholderTextColor]
            )
        }
        isBordered = false
        isBezeled = false
        drawsBackground = false
        backgroundColor = .clear
        focusRingType = .default
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.93, alpha: 1).cgColor
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
    }
}

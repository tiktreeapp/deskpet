//
//  AppKitControlPanelView.swift
//  DeskPet
//

import AppKit
import Combine

@MainActor
final class AppKitControlPanelView: NSView {
    private let appState: AppState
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
        tabView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabView)
        NSLayoutConstraint.activate([
            tabView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            tabView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            tabView.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            tabView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
        ])
    }

    private func rebuildTabs() {
        guard !isRebuildingTabs else {
            hasPendingRebuildRequest = true
            return
        }
        isRebuildingTabs = true
        let selectedIdentifier = tabView.selectedTabViewItem?.identifier as? String
        tabView.tabViewItems.forEach(tabView.removeTabViewItem)

        addTab(id: "assets", title: "素材管理", view: assetView())
        addTab(id: "interactions", title: "交互设置", view: interactionsView())
        addTab(id: "idle", title: "闲置消息", view: idleMessagesView())
        addTab(id: "appearance", title: "外观设置", view: appearanceView())
        addTab(id: "settingsInfo", title: "设置/信息", view: settingsInfoView())

        if let selectedIdentifier,
           let item = tabView.tabViewItems.first(where: { $0.identifier as? String == selectedIdentifier }) {
            tabView.selectTabViewItem(item)
        }
        isRebuildingTabs = false
        if hasPendingRebuildRequest {
            hasPendingRebuildRequest = false
            DispatchQueue.main.async { [weak self] in
                self?.rebuildTabs()
            }
        }
    }

    private func requestRebuildTabs() {
        DispatchQueue.main.async { [weak self] in
            self?.rebuildTabs()
        }
    }

    private func addTab(id: String, title: String, view: NSView) {
        let item = NSTabViewItem(identifier: id)
        item.label = title
        item.view = view
        tabView.addTabViewItem(item)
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
        root.addArrangedSubview(label("提示：iPhone拍摄视频默认mov格式；将转换为透明webp动画。"))

        let uploadStatusBox = NSBox()
        uploadStatusBox.title = ""
        let uploadContent = verticalContainer()
        uploadContent.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)

        uploadContent.addArrangedSubview(label("上传mov", font: .systemFont(ofSize: 13, weight: .semibold)))
        let preview = PetMediaPlaybackView()
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.widthAnchor.constraint(equalToConstant: 120).isActive = true
        preview.heightAnchor.constraint(equalToConstant: 120).isActive = true
        if let pendingConvertedWebP {
            preview.load(url: pendingConvertedWebP.fileURL, fileExtension: pendingConvertedWebP.fileURL.pathExtension.lowercased())
        } else if let pendingUploadURL {
            preview.loadThumbnail(url: pendingUploadURL, fileExtension: pendingUploadURL.pathExtension.lowercased())
        } else {
            preview.showPlaceholder(label: "预览")
        }
        uploadContent.addArrangedSubview(preview)

        let progressLabel = label(uploadProgressMessage)
        progressLabel.lineBreakMode = .byTruncatingMiddle
        uploadContent.addArrangedSubview(progressLabel)
        let progressBar = NSProgressIndicator()
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.doubleValue = min(max(uploadProgressValue, 0), 1)
        uploadContent.addArrangedSubview(progressBar)
        if shouldShowAddButtonForPendingPreview() {
            let addButton = NSButton(title: "添加到素材列表", target: self, action: #selector(addPendingConvertedAsset))
            uploadContent.addArrangedSubview(addButton)
        }
        uploadStatusBox.contentView = uploadContent
        uploadStatusBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 170).isActive = true

        let uploadArea = NSStackView()
        uploadArea.orientation = .horizontal
        uploadArea.alignment = .top
        uploadArea.spacing = 12
        let helpView = assetUploadHelpView()
        helpView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        uploadStatusBox.setContentHuggingPriority(.required, for: .horizontal)
        uploadArea.addArrangedSubview(helpView)
        uploadArea.addArrangedSubview(spacer())
        uploadArea.addArrangedSubview(uploadStatusBox)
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
        list.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

        let selectedPetID = appState.configuration.selectedPetID
        let visibleAssets = appState.configuration.assets.filter { $0.petID == selectedPetID }
        if visibleAssets.isEmpty {
            list.addArrangedSubview(label("该宠物下暂无素材，请上传素材。"))
        }

        for asset in visibleAssets {
            let row = AssetRowView(
                asset: asset,
                selectedAssetID: appState.configuration.selectedAssetID,
                target: self
            )
            row.translatesAutoresizingMaskIntoConstraints = false
            row.setContentHuggingPriority(.defaultLow, for: .horizontal)
            row.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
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
        root.addArrangedSubview(header(title: "交互设置", buttonTitle: "新增按钮", action: #selector(addInteraction)))

        let formList = verticalContainer()
        formList.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

        if appState.configuration.interactionButtons.isEmpty {
            let empty = label("暂无交互动作，请点击右上角“新增按钮”创建。")
            empty.alignment = .left
            formList.addArrangedSubview(empty)
        }

        for button in appState.configuration.interactionButtons {
            let box = NSBox()
            box.title = ""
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
            responseField.target = self
            responseField.action = #selector(updateInteractionTextField(_:))
            responseField.alignment = .left
            content.addArrangedSubview(formRow(title: "回应文案", content: responseField, hint: "用 / 分隔"))

            let promptAfterField = IdentifiedTextField(identifierValue: button.id, fieldType: .promptAfter, string: button.promptAfter)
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
            // 只展示“默认”分组下的动作素材
            let defaultAssets = appState.configuration.assets.filter { $0.petID == "默认" }
            for asset in defaultAssets {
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
            content.addArrangedSubview(formRow(title: "动作", content: modeAndActionRow))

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

        root.addArrangedSubview(scroll(formList))
        return root
    }

    private func idleMessagesView() -> NSView {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .width
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        root.addArrangedSubview(header(title: "闲置消息", buttonTitle: "新增消息", action: #selector(addIdleMessage)))

        let list = verticalContainer()
        list.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

        if appState.configuration.idleMessages.isEmpty {
            list.addArrangedSubview(label("暂无闲置消息，请点击“新增消息”。"))
        }

        for message in appState.configuration.idleMessages {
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

        root.addArrangedSubview(scroll(list))
        return root
    }

    private func appearanceView() -> NSView {
        let view = verticalContainer()
        petSizeValueLabel.stringValue = "宠物尺寸：\(Int(appState.configuration.appearance.petSize)) px"
        view.addArrangedSubview(petSizeValueLabel)

        let sizeSlider = NSSlider(value: appState.configuration.appearance.petSize, minValue: 120, maxValue: 1200, target: self, action: #selector(updatePetSize(_:)))
        sizeSlider.isContinuous = true
        view.addArrangedSubview(sizeSlider)

        messageDurationValueLabel.stringValue = "气泡显示时长：\(String(format: "%.1f", appState.configuration.appearance.messageDisplayDuration)) 秒"
        view.addArrangedSubview(messageDurationValueLabel)
        let durationSlider = NSSlider(value: appState.configuration.appearance.messageDisplayDuration, minValue: 1, maxValue: 12, target: self, action: #selector(updateMessageDuration(_:)))
        durationSlider.isContinuous = true
        view.addArrangedSubview(durationSlider)

        return view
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

    private func formRow(title: String, content: NSView, hint: String? = nil) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10

        let titleLabel = label(hint == nil ? title : "\(title)（\(hint!)）")
        titleLabel.alignment = .left
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.widthAnchor.constraint(equalToConstant: 160).isActive = true

        content.translatesAutoresizingMaskIntoConstraints = false
        content.setContentHuggingPriority(.defaultLow, for: .horizontal)
        content.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        row.addArrangedSubview(titleLabel)
        row.addArrangedSubview(content)
        return row
    }

    private func interactionTitle(for button: InteractionButtonConfig) -> String {
        let emoji = button.emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = button.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return emoji.isEmpty ? name : "\(emoji) \(name)"
    }

    private func assetUploadHelpView() -> NSView {
        let box = NSBox()
        box.title = ""
        box.boxType = .custom
        box.borderType = .lineBorder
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
            ("1、mov视频拍摄或AI生成", .systemFont(ofSize: 13, weight: .semibold)),
            ("1）iPhone拍摄优先纯色或简单背景，方便抠除背景；", .systemFont(ofSize: 13)),
            ("2）通过1-2张宠物照片，AI生成多个<=3秒视频；", .systemFont(ofSize: 13)),
            ("🐱 设置中获取开发者联系方式支持定制 🐶", .systemFont(ofSize: 13)),
            ("2、使用剪映智能抠除视频背景", .systemFont(ofSize: 13, weight: .semibold)),
            ("1）导入视频到剪映，剪辑每个动作视频<=3秒", .systemFont(ofSize: 13)),
            ("2）抠像--智能抠像，抠的不准可通过自定义抠像弥补", .systemFont(ofSize: 13)),
            ("3）抠像描边--单层描边，白色，宽度4-8，适当透明度", .systemFont(ofSize: 13)),
            ("4）导出--mov--视频编码/Apple ProRes4444--保存", .systemFont(ofSize: 13)),
            ("3、“上传mov并扣除背景”，耐心等待转换、添加", .systemFont(ofSize: 13, weight: .semibold))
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

        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            content.topAnchor.constraint(equalTo: root.topAnchor),
            content.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor)
        ])

        return root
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
        guard let selectedPet = selectPetForUpload() else {
            return
        }

        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "请上传不超过3秒的mov格式视频，系统将转换为透明webp动画"
        panel.prompt = "上传素材"
        panel.allowedFileTypes = ["mov"]
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            Task { @MainActor in
                guard let self else { return }
                for fileURL in panel.urls {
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
                        self.uploadProgressMessage = "转换完成：\(converted.fileURL.lastPathComponent)，请点击“添加到素材列表”"
                        self.uploadProgressValue = 1
                    } else {
                        self.uploadProgressMessage = "转换失败：未生成可用素材"
                        self.uploadProgressValue = 0
                    }
                    self.requestRebuildTabs()
                }
                self.uploadProgressMessage = "全部处理完成"
                if self.pendingConvertedWebP == nil {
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
        panel.allowedFileTypes = ["webp"]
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
        panel.allowedFileTypes = ["gif"]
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
        uploadProgressMessage = "已添加到素材列表"
        uploadProgressValue = 1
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
        let alert = NSAlert()
        alert.messageText = "添加宠物"
        alert.informativeText = "请输入宠物名称"
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = "新宠物"
        alert.accessoryView = field

        if alert.runModal() == .alertFirstButtonReturn {
            appState.addPet(name: field.stringValue)
            rebuildTabs()
        }
    }

    @objc private func selectPet(_ sender: IdentifiedButton) {
        appState.selectPet(id: sender.identifierValue)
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
        appState.deleteAsset(id: sender.identifierValue)
        rebuildTabs()
    }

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

    @objc private func addInteraction() {
        let alert = NSAlert()
        alert.messageText = "新增交互"
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")

        let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        nameField.placeholderString = "例如：摸摸"
        alert.accessoryView = nameField

        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        let interactionName = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = interactionName.isEmpty ? "摸摸" : interactionName

        appState.updateConfiguration { config in
            let next = InteractionButtonConfig(
                id: UUID().uuidString,
                emoji: "",
                name: finalName,
                responses: ["喵"],
                mode: .textOnly,
                actionAssetID: nil,
                actionDuration: 2,
                promptBefore: "",
                promptAfter: "",
                voiceAfter: "",
                voiceAfterDisplayName: nil
            )
            config.interactionButtons.append(next)
        }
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
        panel.allowedFileTypes = ["mp3", "wav"]
        panel.message = "请选择 mp3 或 wav 音频文件"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.appState.importInteractionVoice(interactionID: sender.identifierValue, from: url)
                self?.rebuildTabs()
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
            guard let index = config.interactionButtons.firstIndex(where: { $0.id == sender.identifierValue }) else {
                return
            }

            switch sender.popupType {
            case .mode:
                let selectedIndex = max(0, sender.indexOfSelectedItem)
                config.interactionButtons[index].mode = InteractionMode.allCases[selectedIndex]
            case .actionAsset:
                let selectedAssetID = sender.selectedItem?.representedObject as? String
                if selectedAssetID == "__upload_local_asset__" {
                    return
                }
                let cleanedID = (selectedAssetID?.isEmpty == true) ? nil : selectedAssetID
                config.interactionButtons[index].actionAssetID = cleanedID
                config.interactionButtons[index].mode = cleanedID == nil ? .textOnly : .actionAsset
            case .voice:
                let selected = sender.selectedItem?.representedObject as? String ?? ""
                config.interactionButtons[index].voiceAfter = selected
                if selected.isEmpty {
                    config.interactionButtons[index].voiceAfterDisplayName = nil
                } else {
                    config.interactionButtons[index].voiceAfterDisplayName = URL(fileURLWithPath: selected).lastPathComponent
                }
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

    private func uploadInteractionActionAsset(interactionID: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedFileTypes = ["webp", "mp4"]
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
        alert.informativeText = "请输入猫猫随机消息文本"
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "例如：记得喝水哦"
        alert.accessoryView = field

        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        appState.updateConfiguration {
            $0.idleMessages.append(IdleMessageConfig(id: UUID().uuidString, text: text, enabled: true))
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

}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool {
        true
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
        super.init(frame: NSRect(x: 0, y: 0, width: 560, height: 94))
        setup(target: target)
        loadMedia()
        updateSelection(selectedAssetID: selectedAssetID)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 94)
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
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            {
                let c = row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10)
                c.priority = .defaultHigh
                return c
            }(),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])

        mediaView.translatesAutoresizingMaskIntoConstraints = false
        let mediaWidth = mediaView.widthAnchor.constraint(equalToConstant: 76)
        mediaWidth.priority = .defaultHigh
        mediaWidth.isActive = true
        self.mediaWidthConstraint = mediaWidth
        let mediaHeight = mediaView.heightAnchor.constraint(equalToConstant: 76)
        mediaHeight.isActive = true
        self.mediaHeightConstraint = mediaHeight
        row.addArrangedSubview(mediaView)

        let info = NSStackView()
        info.orientation = .vertical
        info.spacing = 5
        info.alignment = .width
        info.setContentHuggingPriority(.defaultLow, for: .horizontal)
        info.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let title = NSTextField(labelWithString: "\(asset.kindLabel) \(asset.name)")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle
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
        actions.spacing = 8
        actions.setContentHuggingPriority(.required, for: .horizontal)
        actions.setContentCompressionResistancePriority(.required, for: .horizontal)
        actions.addArrangedSubview(switchButton)
        let deleteButton = IdentifiedButton(title: "删除", identifierValue: asset.id, target: target, action: #selector(AppKitControlPanelView.deleteAsset(_:)))
        deleteButton.isEnabled = !asset.isBundled
        actions.addArrangedSubview(deleteButton)
        row.addArrangedSubview(actions)
    }

    private func loadMedia() {
        mediaView.isHidden = false
        mediaWidthConstraint?.constant = 76
        mediaHeightConstraint?.constant = 76

        guard let url = resolver.url(for: asset) else {
            mediaView.showPlaceholder(label: "缺失")
            return
        }

        // 性能优化：素材较多时，避免列表全量同时播放解码导致打开面板变慢。
        // 仅当前选中素材播放，其他素材只显示缩略图。
        if isSelected {
            mediaView.load(url: url, fileExtension: asset.fileExtension)
        } else {
            mediaView.loadThumbnail(url: url, fileExtension: asset.fileExtension)
        }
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
        icon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        icon.contentTintColor = .secondaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 15, weight: .medium)
        titleLabel.textColor = .labelColor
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
}

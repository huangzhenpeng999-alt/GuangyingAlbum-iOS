import SwiftUI
import Photos
import UIKit

struct CellFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

struct ContentView: View {
    @StateObject private var discovery = LanDiscovery()
    @StateObject private var photoManager = PhotoManager()
    @StateObject private var engine = TransferEngine()

    @State private var mode = 0 // 0=发送, 1=接收
    @State private var filterMode = 0 // 0=全部, 1=未传, 2=已传
    @State private var selectedPeerIndex = 0
    @State private var speedLimitIndex = 0
    @State private var showManualIp = false
    @State private var manualIpText = ""
    @State private var alertMsg: String?

    // 滑动连选状态
    @State private var cellFrames: [Int: CGRect] = [:]
    @State private var dragStartPos: Int? = nil
    @State private var dragTargetState: Bool = true
    @State private var lastDragPos: Int? = nil

    private let speedOptions: [(String, Int64)] = [
        ("不限速", 0),
        ("限速 1 MB/s (老手机)", 1 * 1024 * 1024),
        ("限速 3 MB/s", 3 * 1024 * 1024),
        ("限速 5 MB/s", 5 * 1024 * 1024),
        ("限速 10 MB/s", 10 * 1024 * 1024)
    ]

    var filteredIndices: [Int] {
        photoManager.items.indices.filter { idx in
            let st = photoManager.items[idx].status
            if filterMode == 1 { return st != .sent }
            if filterMode == 2 { return st == .sent }
            return true
        }
    }

    var selectedCount: Int {
        photoManager.items.filter { $0.isSelected }.count
    }

    var areAllUnsentSelected: Bool {
        let unsent = photoManager.items.filter { $0.status != .sent }
        return !unsent.isEmpty && unsent.allSatisfy { $0.isSelected }
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker("模式", selection: $mode) {
                Text("发送 (A)").tag(0)
                Text("接收 (B)").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.top, 8)
            .onChange(of: mode) { newMode in
                if newMode == 0 {
                    engine.stopReceiver()
                    discovery.startDiscovery()
                    photoManager.requestAndLoad(forDevice: currentPeer?.name)
                } else {
                    discovery.stopDiscovery()
                    engine.startReceiver()
                }
            }

            if mode == 0 {
                senderView
            } else {
                receiverView
            }
        }
        .padding(.horizontal, 16)
        .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
        .onAppear {
            discovery.startDiscovery()
            photoManager.requestAndLoad(forDevice: currentPeer?.name)
        }
        .alert("提示", isPresented: Binding(get: { alertMsg != nil }, set: { if !$0 { alertMsg = nil } })) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(alertMsg ?? "")
        }
        .alert("手动连接接收端", isPresented: $showManualIp) {
            TextField("例如 192.168.1.105", text: $manualIpText)
            Button("连接") {
                let raw = manualIpText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty {
                    let parts = raw.split(separator: ":")
                    let host = String(parts[0])
                    let port = parts.count > 1 ? (UInt16(parts[1]) ?? LanDiscovery.defaultPort) : LanDiscovery.defaultPort
                    let p = PeerDevice(name: "手动设备", host: host, port: port)
                    discovery.peers.removeAll { $0.host == host }
                    discovery.peers.insert(p, at: 0)
                    selectedPeerIndex = 0
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var currentPeer: PeerDevice? {
        guard selectedPeerIndex < discovery.peers.count else { return nil }
        return discovery.peers[selectedPeerIndex]
    }

    private var senderView: some View {
        VStack(spacing: 10) {
            VStack(spacing: 8) {
                HStack {
                    if discovery.peers.isEmpty {
                        Text("正在搜索局域网设备...")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    } else {
                        Picker("设备", selection: $selectedPeerIndex) {
                            ForEach(discovery.peers.indices, id: \.self) { i in
                                Text("\(discovery.peers[i].name) (\(discovery.peers[i].host))").tag(i)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    Spacer()
                    Button("手动 IP") { showManualIp = true }
                        .font(.subheadline.bold())
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.blue.opacity(0.12))
                        .cornerRadius(10)
                }

                Divider()

                HStack {
                    let total = photoManager.items.count
                    let sent = photoManager.items.filter { $0.status == .sent }.count
                    Text("共 \(total) 项 · 已传 \(sent) · 未传 \(total - sent)")
                        .font(.footnote.bold())
                    Spacer()
                    Picker("限速", selection: $speedLimitIndex) {
                        ForEach(speedOptions.indices, id: \.self) { i in
                            Text(speedOptions[i].0).tag(i)
                        }
                    }
                    .pickerStyle(.menu)
                }
            }
            .padding(12)
            .background(Color(UIColor.secondarySystemGroupedBackground))
            .cornerRadius(16)

            Picker("筛选", selection: $filterMode) {
                Text("全部").tag(0)
                Text("未传输").tag(1)
                Text("已传输").tag(2)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 10) {
                Button {
                    if areAllUnsentSelected {
                        for i in photoManager.items.indices {
                            photoManager.items[i].isSelected = false
                        }
                    } else {
                        for i in photoManager.items.indices {
                            photoManager.items[i].isSelected = (photoManager.items[i].status != .sent)
                        }
                    }
                } label: {
                    Text(areAllUnsentSelected ? "取消全选" : "一键全选未传")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.blue.opacity(0.12))
                        .foregroundColor(.blue)
                        .cornerRadius(12)
                }

                Button {
                    startSending()
                } label: {
                    Text(selectedCount > 0 ? "一键传输 (\(selectedCount))" : "一键传输")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(selectedCount > 0 && !engine.isSending ? Color.blue : Color.gray.opacity(0.4))
                        .foregroundColor(.white)
                        .cornerRadius(12)
                }
                .disabled(selectedCount == 0 || engine.isSending)
            }

            if engine.isSending {
                VStack(alignment: .leading, spacing: 6) {
                    Text(engine.sendTitle).font(.footnote.bold()).lineLimit(1)
                    ProgressView(value: engine.sendProgress)
                    HStack {
                        Text(engine.sendDetail).font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Button("暂停") { engine.cancelSend() }
                            .font(.caption.bold())
                            .foregroundColor(.red)
                    }
                }
                .padding(12)
                .background(Color(UIColor.secondarySystemGroupedBackground))
                .cornerRadius(14)
            }

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(Array(filteredIndices.enumerated()), id: \.element) { listPos, itemIdx in
                        AssetCell(item: photoManager.items[itemIdx])
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: CellFrameKey.self,
                                        value: [listPos: geo.frame(in: .named("photoGrid"))]
                                    )
                                }
                            )
                            .onTapGesture {
                                photoManager.items[itemIdx].isSelected.toggle()
                            }
                    }
                }
                .coordinateSpace(name: "photoGrid")
                .onPreferenceChange(CellFrameKey.self) { frames in
                    cellFrames = frames
                }
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.25)
                        .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("photoGrid")))
                        .onChanged { value in
                            switch value {
                            case .second(true, let drag):
                                guard let loc = drag?.location else { return }
                                handleDragAt(point: loc)
                            default:
                                break
                            }
                        }
                        .onEnded { _ in
                            dragStartPos = nil
                            lastDragPos = nil
                        }
                )
            }
        }
    }

    private func handleDragAt(point: CGPoint) {
        guard let hitPos = cellFrames.first(where: { $0.value.contains(point) })?.key else { return }
        let visible = filteredIndices
        guard hitPos >= 0 && hitPos < visible.count else { return }

        if dragStartPos == nil {
            dragStartPos = hitPos
            lastDragPos = hitPos
            let itemIdx = visible[hitPos]
            dragTargetState = !photoManager.items[itemIdx].isSelected
            photoManager.items[itemIdx].isSelected = dragTargetState
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            return
        }

        guard hitPos != lastDragPos, let startPos = dragStartPos else { return }
        lastDragPos = hitPos
        let lo = min(startPos, hitPos)
        let hi = max(startPos, hitPos)
        for p in lo...hi {
            if p >= 0 && p < visible.count {
                photoManager.items[visible[p]].isSelected = dragTargetState
            }
        }
    }

    private var receiverView: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("本机地址: \(LanDiscovery.getLocalIPAddress() ?? "未连接 Wi-Fi") : \(LanDiscovery.defaultPort)")
                    .font(.subheadline.bold())
                Text("保存位置: iPhone 系统「照片」App")
                    .font(.subheadline.bold())
                Text(engine.receiverStatus)
                    .font(.footnote.bold())
                    .foregroundColor(.green)
                ProgressView(value: engine.receiveProgress)
                Text(engine.receiveDetail)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(UIColor.secondarySystemGroupedBackground))
            .cornerRadius(16)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(engine.receiveLogs, id: \.self) { log in
                        Text(log).font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .background(Color(UIColor.secondarySystemGroupedBackground))
            .cornerRadius(16)
        }
    }

    private func startSending() {
        guard let peer = currentPeer else {
            alertMsg = "请先等待发现接收设备，或点「手动 IP」输入地址"
            return
        }
        let selected = photoManager.items.filter { $0.isSelected }
        guard !selected.isEmpty else { return }
        let limit = speedOptions[speedLimitIndex].1
        engine.sendItems(selected, host: peer.host, port: peer.port, deviceName: peer.name, maxBytesPerSec: limit) { doneItem in
            if let idx = photoManager.items.firstIndex(where: { $0.transferKey == doneItem.transferKey }) {
                photoManager.items[idx].status = .sent
                photoManager.items[idx].isSelected = false
            }
        } onFinished: { count, err in
            alertMsg = err ?? "传输完成！共成功传输 \(count) 项"
        }
    }
}

struct AssetCell: View {
    let item: MediaAssetItem
    @State private var thumb: UIImage?

    var body: some View {
        Color.clear
            .frame(height: 112)
            .overlay(
                Group {
                    if let img = thumb {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color.gray.opacity(0.2)
                    }
                }
            )
            .clipped()
            .overlay(
                Group {
                    if item.isSelected {
                        Color.blue.opacity(0.25)
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.blue, lineWidth: 2.5)
                    }
                }
            )
            .overlay(
                VStack {
                    HStack {
                        Spacer()
                        Text(badgeText)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(badgeColor)
                            .cornerRadius(6)
                    }
                    Spacer()
                    HStack {
                        Text(item.formatLabel)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.6))
                            .cornerRadius(4)
                        Spacer()
                        if item.isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.blue)
                                .background(Circle().fill(Color.white))
                        }
                    }
                }
                .padding(4)
            )
            .cornerRadius(8)
            .opacity(item.status == .sent ? 0.75 : 1.0)
            .onAppear {
                let mgr = PHImageManager.default()
                let opts = PHImageRequestOptions()
                opts.deliveryMode = .opportunistic
                mgr.requestImage(for: item.asset, targetSize: CGSize(width: 240, height: 240), contentMode: .aspectFill, options: opts) { img, _ in
                    if let img = img { self.thumb = img }
                }
            }
    }

    private var badgeText: String {
        switch item.status {
        case .sent: return "已传"
        case .partial: return "断点 \(item.progressPercent)%"
        case .unsent: return "未传"
        }
    }

    private var badgeColor: Color {
        switch item.status {
        case .sent: return .green
        case .partial: return .orange
        case .unsent: return Color.black.opacity(0.55)
        }
    }
}

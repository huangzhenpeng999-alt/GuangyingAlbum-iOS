import SwiftUI
import UIKit
import Photos

struct PhotoCollectionView: UIViewRepresentable {
    let items: [MediaAssetItem]
    let visibleIndices: [Int]
    let onToggleIndex: (Int) -> Void
    let onSetSelectionRange: ([Int], Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 4
        layout.minimumLineSpacing = 4
        layout.sectionInset = UIEdgeInsets(top: 4, left: 0, bottom: 16, right: 0)

        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.backgroundColor = .clear
        cv.alwaysBounceVertical = true
        cv.dataSource = context.coordinator
        cv.delegate = context.coordinator
        cv.register(PhotoGridCell.self, forCellWithReuseIdentifier: "PhotoGridCell")

        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.28
        cv.addGestureRecognizer(longPress)

        context.coordinator.collectionView = cv
        return cv
    }

    func updateUIView(_ uiView: UICollectionView, context: Context) {
        context.coordinator.parent = self
        uiView.reloadData()
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
        var parent: PhotoCollectionView
        weak var collectionView: UICollectionView?
        private let imageManager = PHCachingImageManager()

        private var isDragging = false
        private var dragStartPos: Int?
        private var dragLastPos: Int?
        private var dragTargetState = true
        private var autoScrollTimer: Timer?
        private var currentTouchPoint: CGPoint = .zero

        init(_ parent: PhotoCollectionView) {
            self.parent = parent
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            parent.visibleIndices.count
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "PhotoGridCell", for: indexPath) as! PhotoGridCell
            let itemIdx = parent.visibleIndices[indexPath.item]
            let item = parent.items[itemIdx]
            cell.configure(with: item, imageManager: imageManager)
            return cell
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            let itemIdx = parent.visibleIndices[indexPath.item]
            parent.onToggleIndex(itemIdx)
        }

        func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
            let totalWidth = collectionView.bounds.width
            let side = floor((totalWidth - 8) / 3.0)
            return CGSize(width: max(60, side), height: max(60, side))
        }

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard let cv = collectionView else { return }
            let point = gesture.location(in: cv)
            currentTouchPoint = point

            switch gesture.state {
            case .began:
                guard let ip = cv.indexPathForItem(at: point) else { return }
                let pos = ip.item
                guard pos < parent.visibleIndices.count else { return }
                isDragging = true
                dragStartPos = pos
                dragLastPos = pos
                let itemIdx = parent.visibleIndices[pos]
                dragTargetState = !parent.items[itemIdx].isSelected
                parent.onSetSelectionRange([itemIdx], dragTargetState)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                startAutoScrollTimer()

            case .changed:
                guard isDragging else { return }
                updateDragSelection(at: point)

            case .ended, .cancelled, .failed:
                isDragging = false
                dragStartPos = nil
                dragLastPos = nil
                stopAutoScrollTimer()

            default:
                break
            }
        }

        private func updateDragSelection(at point: CGPoint) {
            guard let cv = collectionView,
                  let ip = cv.indexPathForItem(at: point),
                  let startPos = dragStartPos else { return }
            let pos = ip.item
            if pos == dragLastPos { return }
            dragLastPos = pos

            let lo = min(startPos, pos)
            let hi = max(startPos, pos)
            var indicesToUpdate: [Int] = []
            for p in lo...hi where p >= 0 && p < parent.visibleIndices.count {
                let itemIdx = parent.visibleIndices[p]
                if parent.items[itemIdx].isSelected != dragTargetState {
                    indicesToUpdate.append(itemIdx)
                }
            }
            if !indicesToUpdate.isEmpty {
                parent.onSetSelectionRange(indicesToUpdate, dragTargetState)
            }
        }

        private func startAutoScrollTimer() {
            stopAutoScrollTimer()
            autoScrollTimer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
                guard let self = self, self.isDragging, let cv = self.collectionView else { return }
                let yInView = self.currentTouchPoint.y - cv.contentOffset.y
                let edge: CGFloat = 56
                var delta: CGFloat = 0
                if yInView < edge {
                    delta = -10
                } else if yInView > cv.bounds.height - edge {
                    delta = 10
                }
                if delta != 0 {
                    let maxOffsetY = max(0, cv.contentSize.height - cv.bounds.height)
                    let nextY = min(maxOffsetY, max(0, cv.contentOffset.y + delta))
                    if nextY != cv.contentOffset.y {
                        cv.contentOffset.y = nextY
                        self.currentTouchPoint.y += (nextY - cv.contentOffset.y)
                        self.updateDragSelection(at: CGPoint(x: self.currentTouchPoint.x, y: nextY + min(max(yInView, 10), cv.bounds.height - 10)))
                    }
                }
            }
        }

        private func stopAutoScrollTimer() {
            autoScrollTimer?.invalidate()
            autoScrollTimer = nil
        }
    }
}

final class PhotoGridCell: UICollectionViewCell {
    private let imageView = UIImageView()
    private let selectedOverlay = UIView()
    private let statusLabel = UILabel()
    private let formatLabel = UILabel()
    private let checkLabel = UILabel()

    private var currentRequestId: PHImageRequestID = PHInvalidImageRequestID
    private weak var currentManager: PHImageManager?
    private var representedId: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 8
        contentView.layer.masksToBounds = true
        contentView.backgroundColor = UIColor.systemGray5

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.frame = contentView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(imageView)

        selectedOverlay.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.25)
        selectedOverlay.layer.borderColor = UIColor.systemBlue.cgColor
        selectedOverlay.layer.borderWidth = 2.5
        selectedOverlay.layer.cornerRadius = 8
        selectedOverlay.frame = contentView.bounds
        selectedOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        selectedOverlay.isHidden = true
        contentView.addSubview(selectedOverlay)

        statusLabel.font = .systemFont(ofSize: 10, weight: .bold)
        statusLabel.textColor = .white
        statusLabel.textAlignment = .center
        statusLabel.layer.cornerRadius = 5
        statusLabel.layer.masksToBounds = true
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(statusLabel)

        formatLabel.font = .systemFont(ofSize: 9, weight: .bold)
        formatLabel.textColor = .white
        formatLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        formatLabel.textAlignment = .center
        formatLabel.layer.cornerRadius = 4
        formatLabel.layer.masksToBounds = true
        formatLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(formatLabel)

        checkLabel.text = "✓"
        checkLabel.font = .systemFont(ofSize: 12, weight: .bold)
        checkLabel.textColor = .white
        checkLabel.backgroundColor = UIColor.systemBlue
        checkLabel.textAlignment = .center
        checkLabel.layer.cornerRadius = 10
        checkLabel.layer.masksToBounds = true
        checkLabel.translatesAutoresizingMaskIntoConstraints = false
        checkLabel.isHidden = true
        contentView.addSubview(checkLabel)

        NSLayoutConstraint.activate([
            statusLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            statusLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            statusLabel.heightAnchor.constraint(equalToConstant: 17),
            statusLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),

            formatLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            formatLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            formatLabel.heightAnchor.constraint(equalToConstant: 16),
            formatLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 28),

            checkLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            checkLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            checkLabel.widthAnchor.constraint(equalToConstant: 20),
            checkLabel.heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        if currentRequestId != PHInvalidImageRequestID {
            currentManager?.cancelImageRequest(currentRequestId)
            currentRequestId = PHInvalidImageRequestID
        }
        imageView.image = nil
        representedId = nil
    }

    func configure(with item: MediaAssetItem, imageManager: PHImageManager) {
        representedId = item.transferKey
        currentManager = imageManager

        switch item.status {
        case .sent:
            statusLabel.text = " 已传 "
            statusLabel.backgroundColor = UIColor.systemGreen
            imageView.alpha = 0.72
        case .partial:
            statusLabel.text = " 断点 \(item.progressPercent)% "
            statusLabel.backgroundColor = UIColor.systemOrange
            imageView.alpha = 1.0
        case .unsent:
            statusLabel.text = " 未传 "
            statusLabel.backgroundColor = UIColor.black.withAlphaComponent(0.58)
            imageView.alpha = 1.0
        }

        formatLabel.text = " \(item.formatLabel) "
        selectedOverlay.isHidden = !item.isSelected
        checkLabel.isHidden = !item.isSelected

        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.isNetworkAccessAllowed = false
        opts.resizeMode = .fast
        currentRequestId = imageManager.requestImage(
            for: item.asset,
            targetSize: CGSize(width: 220, height: 220),
            contentMode: .aspectFill,
            options: opts
        ) { [weak self] img, _ in
            guard let self = self, self.representedId == item.transferKey, let img = img else { return }
            self.imageView.image = img
        }
    }
}

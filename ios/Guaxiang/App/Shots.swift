#if DEBUG
    import SwiftUI
    import UIKit

    /// 雲端截圖檢查用的啟動參數（模擬器沒有原深感相機）。只在 Debug 版，正式版編不進去。
    /// -shotSeal 1：直接到掃描頁，用假的資料收滿 30 張。-shotOpening 1：用同一份假資料直接出一份新報告。
    /// -shotLinger 秒數：蓋印和開卷停住時多停幾秒（Beat.linger）
    /// -shotShop ok：假的商店，不問 Apple，買了就成功。down：價格一直讀不到。owned：一打開就買過完整版。
    /// 雲端模擬器上 StoreKit 的測試商店起不來，會連到真的沙盒、跳出 Apple 登入
    enum Shots {
        static var seal: Bool { UserDefaults.standard.bool(forKey: "shotSeal") }
        static var opening: Bool { UserDefaults.standard.bool(forKey: "shotOpening") }
        static var shop: String? { UserDefaults.standard.string(forKey: "shotShop") }

        @MainActor static func run(_ model: AppModel) {
            guard seal || opening else { return }
            Task { @MainActor in
                // 等首頁先出來，跟平常一樣是從首頁推進去
                try? await Task.sleep(for: .seconds(1))
                if seal {
                    model.path = [.consent, .scan]
                } else {
                    model.capture = capture()
                    model.finish(hairRatio: 0.43, hairY: place(CGPoint(x: 201, y: 104)).y)
                }
            }
        }

        /// 假的一次掃描：點照線描臉的座標擺，照片是畫出來的
        static func capture() -> ScanCapture {
            var frame: FaceFrame = [:]
            var marks = PhotoMarks()
            for (lm, p) in spots {
                let x = Double(p.x - 201) * 0.0009, y = Double(p.y - 200) * 0.0009
                frame[lm] = Pt(x: x, y: y, z: 0)
                marks[lm] = place(p)
            }
            marks.brows = [line([146, 174, 169, 165, 190, 170]), line([212, 170, 233, 165, 256, 174])]
            marks.eyes = [line([150, 194, 169, 187, 188, 194, 169, 200]), line([214, 194, 233, 187, 252, 194, 233, 200])]
            marks.lips = line([180, 276, 201, 272, 222, 276, 201, 288])
            let best = BestShot(image: photo(), frame: frame, marks: marks)
            let count = ScanGate.needFrames
            return ScanCapture(
                frames: [FaceFrame](repeating: frame, count: count), lights: [Double](repeating: 140, count: count),
                best: best, gaps: [])
        }

        private static let photoSize = CGSize(width: 900, height: 1200)
        private static let zoom: CGFloat = 2.6

        private static func pixel(_ p: CGPoint) -> CGPoint {
            CGPoint(x: photoSize.width / 2 + (p.x - 201) * zoom, y: photoSize.height / 2 + (p.y - 200) * zoom)
        }

        private static func place(_ p: CGPoint) -> UV {
            let q = pixel(p)
            return UV(x: Double(q.x / photoSize.width), y: Double(q.y / photoSize.height))
        }

        private static func line(_ n: [CGFloat]) -> [UV] {
            stride(from: 0, to: n.count - 1, by: 2).map { place(CGPoint(x: n[$0], y: n[$0 + 1])) }
        }

        private static func photo() -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: photoSize, format: format).image { context in
                UIColor(white: 0.42, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: photoSize))
                let a = pixel(CGPoint(x: 118, y: 60)), b = pixel(CGPoint(x: 284, y: 330))
                UIColor(red: 0.86, green: 0.70, blue: 0.58, alpha: 1).setFill()
                UIBezierPath(ovalIn: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)).fill()
                UIColor(white: 0.18, alpha: 1).setFill()
                for spot in [CGPoint(x: 169, y: 193), CGPoint(x: 233, y: 193), CGPoint(x: 201, y: 279)] {
                    let c = pixel(spot)
                    UIBezierPath(ovalIn: CGRect(x: c.x - 34, y: c.y - 12, width: 68, height: 24)).fill()
                }
            }
        }

        private static let spots: [LM: CGPoint] = [
            .cheekR: CGPoint(x: 122, y: 214), .cheekL: CGPoint(x: 280, y: 214),
            .glabella: CGPoint(x: 201, y: 172), .subnasale: CGPoint(x: 201, y: 242),
            .chin: CGPoint(x: 201, y: 330), .top: CGPoint(x: 201, y: 104),
            .templeR: CGPoint(x: 138, y: 142), .templeL: CGPoint(x: 264, y: 142),
            .jawR: CGPoint(x: 142, y: 286), .jawL: CGPoint(x: 260, y: 286),
            .eyeOuterR: CGPoint(x: 150, y: 194), .eyeInnerR: CGPoint(x: 188, y: 194),
            .eyeOuterL: CGPoint(x: 252, y: 194), .eyeInnerL: CGPoint(x: 214, y: 194),
            .eyeTopR: CGPoint(x: 169, y: 187), .eyeBottomR: CGPoint(x: 169, y: 200),
            .eyeTopL: CGPoint(x: 233, y: 187), .eyeBottomL: CGPoint(x: 233, y: 200),
            .browTailR: CGPoint(x: 146, y: 174), .browHeadR: CGPoint(x: 190, y: 170),
            .browTailL: CGPoint(x: 256, y: 174), .browHeadL: CGPoint(x: 212, y: 170),
            .noseRoot: CGPoint(x: 201, y: 192), .noseTip: CGPoint(x: 201, y: 236),
            .noseBridge1: CGPoint(x: 201, y: 202), .noseBridge2: CGPoint(x: 201, y: 212),
            .noseBridge3: CGPoint(x: 201, y: 222), .noseBridge4: CGPoint(x: 201, y: 230),
            .mouthR: CGPoint(x: 180, y: 276), .mouthL: CGPoint(x: 222, y: 276),
            .lipTop: CGPoint(x: 201, y: 272), .lipInnerTop: CGPoint(x: 201, y: 276),
            .lipInnerBottom: CGPoint(x: 201, y: 277), .lipBottom: CGPoint(x: 201, y: 288),
            .pupilR: CGPoint(x: 169, y: 193), .pupilL: CGPoint(x: 233, y: 193),
            .cheekFrontR: CGPoint(x: 150, y: 226), .cheekFrontL: CGPoint(x: 252, y: 226)
        ]
    }

    extension FaceScanSession {
        /// 假的掃描：照平常的速度一張一張收滿，最後交出同一種東西
        func startFakeScan() -> Task<Void, Never> {
            Task { @MainActor [weak self] in
                for n in 1...ScanGate.needFrames {
                    try? await Task.sleep(for: .milliseconds(90))
                    guard !Task.isCancelled, let self else { return }
                    self.isGood = true
                    self.hint = "很好，保持不動"
                    self.count = n
                }
                self?.hint = "掃描完成"
                self?.finished = Shots.capture()
            }
        }
    }
#endif

import AVFoundation
import Combine
import SwiftUI

/// Turns the camera on for the Mirror tab and makes sure it goes off again.
@MainActor
private final class MirrorCamera {
    static let shared = MirrorCamera()
    private let webcam = WebcamManager.shared
    private var wanted = false
    private var guardUntil = Date.distantPast
    private var watcher: AnyCancellable?

    private init() {
        // Starting takes a moment, so leaving the tab quickly could let the camera start afterward.
        watcher = webcam.$isSessionRunning.receive(on: DispatchQueue.main).sink { [weak self] running in
            MainActor.assumeIsolated {
                guard let self, running, !self.wanted, Date() < self.guardUntil else { return }
                self.webcam.stopSession()
            }
        }
    }

    func start() {
        wanted = true
        if AVCaptureDevice.authorizationStatus(for: .video) == .authorized { webcam.startSession() }
        webcam.checkAndRequestVideoAuthorization()
    }

    func allowed() { if wanted, !webcam.isSessionRunning { webcam.startSession() } }

    func stop() {
        wanted = false
        guardUntil = Date() + 10
        webcam.stopSession()
    }
}

struct MirrorView: View {
    @ObservedObject private var webcam = WebcamManager.shared
    private let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

    var body: some View {
        ZStack {
            shape.fill(.white.opacity(0.06))
            if let layer = webcam.previewLayer, webcam.isSessionRunning {
                MirrorPicture(picture: layer).scaleEffect(x: -1, y: 1)
            } else if webcam.authorizationStatus == .denied || webcam.authorizationStatus == .restricted {
                Button("Allow the camera in Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                }
            } else {
                Image(systemName: "web.camera").font(.title2).foregroundStyle(.gray)
            }
        }
        .clipShape(shape)
        .padding(.top, 8)
        .onAppear { MirrorCamera.shared.start() }
        .onDisappear { MirrorCamera.shared.stop() }
        .onChange(of: webcam.authorizationStatus) { _, status in if status == .authorized { MirrorCamera.shared.allowed() } }
    }
}

/// Keeps the picture filling its space while the notch grows.
private struct MirrorPicture: NSViewRepresentable {
    let picture: AVCaptureVideoPreviewLayer

    final class PictureView: NSView {
        var picture: CALayer? {
            didSet {
                guard picture !== oldValue else { return }
                oldValue?.removeFromSuperlayer()
                picture.map { layer?.addSublayer($0) }
                needsLayout = true
            }
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture?.frame = bounds
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> PictureView {
        let view = PictureView()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: PictureView, context: Context) {
        picture.videoGravity = .resizeAspectFill
        view.picture = picture
    }
}

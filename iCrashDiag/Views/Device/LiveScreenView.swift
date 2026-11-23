import AppKit
import SwiftUI

/// The iPhone's screen inside the device page's phone frame: the live picture once the capture
/// session runs (`ScreenMirror`, the road QuickTime takes), and until then what is going on, in
/// the screen's own black.
///
/// The session runs only while this view is on screen: the iPhone shows a recording indicator
/// as long as it does.
struct LiveScreenView: View {
    @Environment(AppViewModel.self) private var viewModel
    let udid: String
    let pairing: PairingState

    var body: some View {
        ZStack {
            Color.black
            MirrorPreview(mirror: viewModel.screenMirror, state: viewModel.mirrorState)
            if viewModel.mirrorState != .live {
                ScreenStatus(state: viewModel.mirrorState, pairing: pairing)
            }
        }
        .onAppear { viewModel.startMirroring(udid: udid) }
        .onChange(of: udid) { _, newUDID in viewModel.startMirroring(udid: newUDID) }
        .onDisappear { viewModel.stopMirroring() }
    }
}

/// What the phone frame shows while there is no picture. Separate from `LiveScreenView` so the
/// capture bench can render every state without a camera session.
struct ScreenStatus: View {
    let state: MirrorState
    let pairing: PairingState

    var body: some View {
        VStack(spacing: 10) {
            content
        }
        .multilineTextAlignment(.center)
        // The screen is black in both themes: its text is white, whatever the window's appearance.
        .foregroundStyle(.white.opacity(0.62))
        .font(.system(size: 11.5))
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The spinner and controls follow the colour scheme: in a light window they were dark
        // grey on the black screen, i.e. invisible.
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .live:
            EmptyView()
        case .idle, .waitingForDevice:
            if pairing == .paired {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text("Connecting to the screen…", bundle: .module)
            } else {
                // QuickTime's road needs a trusted iPhone too: no spinner that would never end.
                symbol("lock")
                Text("The screen appears once this Mac is trusted.", bundle: .module)
            }
        case .needsPermission:
            symbol("video")
            Text("macOS asks to allow the camera: the iPhone's screen arrives through it, like in QuickTime.", bundle: .module)
        case .denied:
            symbol("video.slash")
            Text("Screen not allowed", bundle: .module)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            Text("Allow iCrashDiag in System Settings › Privacy › Camera.", bundle: .module)
            Button {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Text("Open Settings", bundle: .module)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(.white.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)
        case .failed(let message):
            symbol("exclamationmark.triangle")
            Text("Screen unavailable", bundle: .module)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            Text(verbatim: message)
                .font(.system(size: 10.5))
                .lineLimit(4)
                .textSelection(.enabled)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 20, weight: .light))
            .foregroundStyle(.white.opacity(0.5))
            .accessibilityHidden(true)
    }
}

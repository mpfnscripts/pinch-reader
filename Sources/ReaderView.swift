import SwiftUI

struct ReaderView: View {

    @StateObject private var model: ReaderModel
    @StateObject private var detector = HandGestureDetector()

    @AppStorage("gesturesEnabled") private var gesturesEnabled = true
    @AppStorage("showCameraPreview") private var showCameraPreview = true
    @AppStorage("showGestureReadout") private var showReadout = false
    @AppStorage("gestureSensitivity") private var sensitivity = 0.5
    @AppStorage("rightToLeft") private var rightToLeft = false
    @AppStorage("pageCurl") private var pageCurl = true

    @State private var showControls = true
    @State private var showSettings = false
    @State private var flash: PageGesture?
    @State private var scrubValue: Double = 0
    @State private var isScrubbing = false

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    init(item: ReaderItem) {
        _model = StateObject(wrappedValue: ReaderModel(item: item))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if model.failed {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text(model.item.failureMessage)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Button("Back to library") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
                .foregroundColor(.white)
            } else {
                PageView(
                    image: model.image,
                    pageIndex: model.index,
                    direction: model.direction,
                    animate: pageCurl,
                    onTap: handleTap,
                    onSwipe: handleSwipe
                )
                .ignoresSafeArea()

                if model.pageLoadFailed {
                    Button { model.retry() } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.clockwise.circle.fill").font(.largeTitle)
                            Text("Couldn't load page \(model.index + 1). Tap to retry.")
                                .font(.footnote)
                        }
                        .padding(16)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .foregroundColor(.white)
                } else if model.image == nil {
                    ProgressView().tint(.white)
                }

                if model.atEnd {
                    endCard
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }

            if let flash {
                flashBadge(flash)
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            overlays
        }
        .statusBarHidden(!showControls)
        .sheet(isPresented: $showSettings) { ReaderSettingsView() }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            detector.sensitivity = sensitivity
            detector.showReadout = showReadout
            if gesturesEnabled { detector.start() }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            detector.stop()
            model.close()
        }
        .onChange(of: gesturesEnabled) { enabled in
            enabled ? detector.start() : detector.stop()
        }
        .onChange(of: sensitivity) { detector.sensitivity = $0 }
        .onChange(of: showReadout) { detector.showReadout = $0 }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                if gesturesEnabled { detector.start() }
            } else {
                detector.stop()
            }
        }
        .onReceive(detector.$lastEvent.compactMap { $0 }) { event in
            apply(event.gesture)
        }
    }

    // MARK: Actions

    private func apply(_ gesture: PageGesture) {
        switch gesture {
        case .next: model.next()
        case .previous: model.previous()
        }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) { flash = gesture }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            withAnimation(.easeOut(duration: 0.2)) {
                if flash == gesture { flash = nil }
            }
        }
    }

    private func handleTap(_ x: CGFloat) {
        if x < 0.3 {
            rightToLeft ? model.next() : model.previous()
        } else if x > 0.7 {
            rightToLeft ? model.previous() : model.next()
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
        }
    }

    private func handleSwipe(_ direction: UISwipeGestureRecognizer.Direction) {
        let forward = direction == .left
        (forward != rightToLeft) ? model.next() : model.previous()
    }

    // MARK: Overlays

    private var overlays: some View {
        VStack(spacing: 0) {
            if showControls {
                topBar.transition(.move(edge: .top).combined(with: .opacity))
            }
            if detector.permissionDenied && gesturesEnabled {
                permissionBanner
            }
            Spacer()
            HStack(alignment: .bottom) {
                Spacer()
                if gesturesEnabled && showCameraPreview && detector.isRunning {
                    cameraBadge
                }
            }
            .padding(12)
            if showControls && model.pageCount > 1 {
                bottomBar.transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 18) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.title3.weight(.semibold))
            }
            Text(model.item.title)
                .font(.headline)
                .lineLimit(1)
            Spacer()
            Button { gesturesEnabled.toggle() } label: {
                Image(systemName: gesturesEnabled ? "hand.raised.fill" : "hand.raised.slash")
                    .font(.title3)
            }
            Button { showSettings = true } label: {
                Image(systemName: "gearshape").font(.title3)
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var bottomBar: some View {
        let shown = isScrubbing ? scrubValue : Double(model.index)
        return VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubValue : Double(model.index) },
                    set: { scrubValue = $0 }
                ),
                in: 0...Double(max(model.pageCount - 1, 1)),
                step: 1,
                onEditingChanged: { editing in
                    if editing {
                        scrubValue = Double(model.index)
                        isScrubbing = true
                    } else {
                        isScrubbing = false
                        model.go(to: Int(scrubValue.rounded()))
                    }
                }
            )
            .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
            Text("\(Int(shown) + 1) / \(model.pageCount)")
                .font(.caption.monospacedDigit())
                .foregroundColor(.white.opacity(0.85))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var cameraBadge: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if showReadout {
                Text(detector.readout)
                    .font(.caption2.monospaced())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.6))
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            CameraPreview(session: detector.session)
                .frame(width: 78, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(detector.handVisible ? Color.green : Color.white.opacity(0.35), lineWidth: 3)
                )
                .shadow(radius: 6)
                .onTapGesture { showCameraPreview = false }
        }
    }

    private var permissionBanner: some View {
        HStack {
            Image(systemName: "video.slash")
            Text("Camera access is off, so hand gestures can't work.")
                .font(.footnote)
            Spacer()
            Button("Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(.footnote.bold())
        }
        .foregroundColor(.white)
        .padding(12)
        .background(Color.red.opacity(0.8))
    }

    private var endCard: some View {
        VStack(spacing: 6) {
            Text("End of \(model.item.title)")
                .font(.headline)
                .multilineTextAlignment(.center)
            if let next = model.upNextTitle {
                Text("Flip forward again to open")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.7))
                Text(next)
                    .font(.subheadline.bold())
                    .multilineTextAlignment(.center)
            } else {
                Text("That's the last page.")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.7))
            }
        }
        .foregroundColor(.white)
        .padding(18)
        .frame(maxWidth: 300)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func flashBadge(_ gesture: PageGesture) -> some View {
        Image(systemName: gesture == .next ? "chevron.right.circle.fill" : "chevron.left.circle.fill")
            .font(.system(size: 72))
            .foregroundStyle(.white, Color.accentColor)
            .shadow(radius: 10)
    }
}

struct ReaderSettingsView: View {
    @AppStorage("gesturesEnabled") private var gesturesEnabled = true
    @AppStorage("showCameraPreview") private var showCameraPreview = true
    @AppStorage("showGestureReadout") private var showReadout = false
    @AppStorage("gestureSensitivity") private var sensitivity = 0.5
    @AppStorage("rightToLeft") private var rightToLeft = false
    @AppStorage("pageCurl") private var pageCurl = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Pinch thumb + index finger → next page", systemImage: "hand.point.up.left.fill")
                    Label("Touch thumb + pinky → previous page", systemImage: "hand.raised.fill")
                } header: {
                    Text("Hand gestures")
                } footer: {
                    Text("Hold your hand where the front camera can see it. Open your hand between flips. The camera preview border turns green when a hand is detected.")
                }

                Section {
                    Toggle("Flip pages with gestures", isOn: $gesturesEnabled)
                    Toggle("Show camera preview", isOn: $showCameraPreview)
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Sensitivity")
                            Spacer()
                            Text("\(Int(sensitivity * 100))%").foregroundColor(.secondary)
                        }
                        Slider(value: $sensitivity, in: 0...1)
                    }
                    Toggle("Show finger-distance readout", isOn: $showReadout)
                } footer: {
                    Text("Raise sensitivity if flips don't trigger; lower it if pages flip by accident.")
                }

                Section("Reading") {
                    Toggle("Right-to-left (manga)", isOn: $rightToLeft)
                    Toggle("Page curl animation", isOn: $pageCurl)
                }

                Section {
                    Text("Tap the left or right edge to flip, tap the middle to show or hide controls, double-tap or pinch the screen to zoom.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

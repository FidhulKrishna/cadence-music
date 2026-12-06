import SwiftUI

/// Live audio-reactive vertical harmonic bars synced to AVAudioPlayer meters.
public struct AudioVisualizerView: View {
    public let levels: [Double]
    public let isPlaying: Bool
    public var barCount: Int = 7
    public var accentColor: Color = .white
    public var secondaryColor: Color = CadenceTheme.emberGlow
    public var height: CGFloat = 18

    public init(
        levels: [Double],
        isPlaying: Bool,
        barCount: Int = 7,
        accentColor: Color = .white,
        secondaryColor: Color = CadenceTheme.emberGlow,
        height: CGFloat = 18
    ) {
        self.levels = levels
        self.isPlaying = isPlaying
        self.barCount = barCount
        self.accentColor = accentColor
        self.secondaryColor = secondaryColor
        self.height = height
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<barCount, id: \.self) { index in
                let level = sampleLevel(at: index)
                let barH = max(3.5, (isPlaying ? level : 0.16) * height)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [accentColor, secondaryColor],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 2.6, height: barH)
                    .animation(.easeOut(duration: 0.09), value: barH)
            }
        }
        .frame(height: height)
    }

    private func sampleLevel(at index: Int) -> Double {
        guard !levels.isEmpty else { return 0.2 }
        let mapped = (index * levels.count) / max(barCount, 1)
        return levels[min(mapped, levels.count - 1)]
    }
}

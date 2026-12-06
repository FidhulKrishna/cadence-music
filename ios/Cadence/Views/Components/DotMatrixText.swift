import SwiftUI

/// Pure 5x7 LED dot-matrix typography matching Template 1 & Template 3 aesthetic.
public struct DotMatrixText: View {
    public let text: String
    public var dotSize: CGFloat = 3.2
    public var dotSpacing: CGFloat = 1.6
    public var charSpacing: CGFloat = 5.0
    public var color: Color = .white
    public var glowColor: Color? = nil

    public init(
        _ text: String,
        dotSize: CGFloat = 3.2,
        dotSpacing: CGFloat = 1.6,
        charSpacing: CGFloat = 5.0,
        color: Color = .white,
        glowColor: Color? = nil
    ) {
        self.text = text
        self.dotSize = dotSize
        self.dotSpacing = dotSpacing
        self.charSpacing = charSpacing
        self.color = color
        self.glowColor = glowColor
    }

    public var body: some View {
        let chars = Array(text)
        let totalWidth = chars.enumerated().reduce(CGFloat(0)) { acc, pair in
            let cols = Self.glyph(for: pair.element).first?.count ?? 3
            let w = CGFloat(cols) * dotSize + CGFloat(max(cols - 1, 0)) * dotSpacing
            return acc + w + (pair.offset < chars.count - 1 ? charSpacing : 0)
        }
        let totalHeight = 7 * dotSize + 6 * dotSpacing

        Canvas { ctx, _ in
            var cursorX: CGFloat = 0
            for ch in chars {
                let grid = Self.glyph(for: ch)
                let cols = grid.first?.count ?? 3
                for (rowIdx, row) in grid.enumerated() {
                    for (colIdx, on) in row.enumerated() where on == 1 {
                        let x = cursorX + CGFloat(colIdx) * (dotSize + dotSpacing)
                        let y = CGFloat(rowIdx) * (dotSize + dotSpacing)
                        let rect = CGRect(x: x, y: y, width: dotSize, height: dotSize)
                        ctx.fill(Path(ellipseIn: rect), with: .color(color))
                    }
                }
                cursorX += CGFloat(cols) * dotSize + CGFloat(max(cols - 1, 0)) * dotSpacing + charSpacing
            }
        }
        .frame(width: max(totalWidth, 1), height: totalHeight)
        .shadow(color: (glowColor ?? color).opacity(0.45), radius: glowColor != nil ? 6 : 2)
    }

    private static func glyph(for ch: Character) -> [[Int]] {
        switch ch {
        case "0": return [
            [0,1,1,1,0],[1,0,0,0,1],[1,0,0,1,1],[1,0,1,0,1],[1,1,0,0,1],[1,0,0,0,1],[0,1,1,1,0]
        ]
        case "1": return [
            [0,0,1,0,0],[0,1,1,0,0],[0,0,1,0,0],[0,0,1,0,0],[0,0,1,0,0],[0,0,1,0,0],[0,1,1,1,0]
        ]
        case "2": return [
            [0,1,1,1,0],[1,0,0,0,1],[0,0,0,0,1],[0,0,1,1,0],[0,1,0,0,0],[1,0,0,0,0],[1,1,1,1,1]
        ]
        case "3": return [
            [1,1,1,1,0],[0,0,0,0,1],[0,0,0,0,1],[0,1,1,1,0],[0,0,0,0,1],[0,0,0,0,1],[1,1,1,1,0]
        ]
        case "4": return [
            [0,0,0,1,0],[0,0,1,1,0],[0,1,0,1,0],[1,0,0,1,0],[1,1,1,1,1],[0,0,0,1,0],[0,0,0,1,0]
        ]
        case "5": return [
            [1,1,1,1,1],[1,0,0,0,0],[1,1,1,1,0],[0,0,0,0,1],[0,0,0,0,1],[1,0,0,0,1],[0,1,1,1,0]
        ]
        case "6": return [
            [0,1,1,1,0],[1,0,0,0,0],[1,0,0,0,0],[1,1,1,1,0],[1,0,0,0,1],[1,0,0,0,1],[0,1,1,1,0]
        ]
        case "7": return [
            [1,1,1,1,1],[0,0,0,0,1],[0,0,0,1,0],[0,0,1,0,0],[0,1,0,0,0],[0,1,0,0,0],[0,1,0,0,0]
        ]
        case "8": return [
            [0,1,1,1,0],[1,0,0,0,1],[1,0,0,0,1],[0,1,1,1,0],[1,0,0,0,1],[1,0,0,0,1],[0,1,1,1,0]
        ]
        case "9": return [
            [0,1,1,1,0],[1,0,0,0,1],[1,0,0,0,1],[0,1,1,1,1],[0,0,0,0,1],[0,0,0,0,1],[0,1,1,1,0]
        ]
        case ":": return [
            [0,0],[0,0],[1,0],[0,0],[1,0],[0,0],[0,0]
        ]
        case ".": return [
            [0,0],[0,0],[0,0],[0,0],[0,0],[0,0],[1,0]
        ]
        case "-": return [
            [0,0,0],[0,0,0],[0,0,0],[1,1,1],[0,0,0],[0,0,0],[0,0,0]
        ]
        case "k", "K": return [
            [1,0,0,1],[1,0,1,0],[1,1,0,0],[1,0,1,0],[1,0,0,1],[1,0,0,1],[1,0,0,1]
        ]
        case "b", "B": return [
            [1,1,1,0],[1,0,0,1],[1,0,0,1],[1,1,1,0],[1,0,0,1],[1,0,0,1],[1,1,1,0]
        ]
        case "i", "I": return [
            [1,1,1],[0,1,0],[0,1,0],[0,1,0],[0,1,0],[0,1,0],[1,1,1]
        ]
        case "t", "T": return [
            [1,1,1,1,1],[0,0,1,0,0],[0,0,1,0,0],[0,0,1,0,0],[0,0,1,0,0],[0,0,1,0,0],[0,0,1,0,0]
        ]
        case "H": return [
            [1,0,0,1],[1,0,0,1],[1,0,0,1],[1,1,1,1],[1,0,0,1],[1,0,0,1],[1,0,0,1]
        ]
        case "z", "Z": return [
            [1,1,1,1],[0,0,0,1],[0,0,1,0],[0,1,0,0],[1,0,0,0],[1,0,0,0],[1,1,1,1]
        ]
        case " ": return [
            [0,0],[0,0],[0,0],[0,0],[0,0],[0,0],[0,0]
        ]
        default: return [
            [0,1,0],[0,0,0],[0,1,0],[0,1,0],[0,1,0],[0,1,0],[0,1,0]
        ]
        }
    }
}

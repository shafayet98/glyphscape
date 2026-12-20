import Foundation

/// Fit artwork to the display's actual pixel budget. A Menlo cell needs
/// about five pixels across and nine down for the denser characters at 1×.
package struct ArtworkGrid {
    package let columns: Int
    package let rows: Int
    package let fontSize: CGFloat
    package let advance: CGFloat
    package let lineHeight: CGFloat

    package init(size: CGSize, scale: CGFloat) {
        let width = max(1, (size.width * scale).rounded())
        let height = max(1, (size.height * scale).rounded())
        let cellWidth = max(5, width / CGFloat(Renderer.maxArtColumns),
                            height / (1.8 * CGFloat(Renderer.maxArtRows)))
        let cellHeight = (cellWidth * 1.8).rounded()
        columns = min(Renderer.maxArtColumns, max(1, Int((width / cellWidth).rounded(.down))))
        rows = min(Renderer.maxArtRows, max(1, Int((height / cellHeight).rounded(.down))))
        advance = size.width / CGFloat(columns)
        lineHeight = size.height / CGFloat(rows)
        fontSize = cellWidth / (0.602 * scale)
    }
}

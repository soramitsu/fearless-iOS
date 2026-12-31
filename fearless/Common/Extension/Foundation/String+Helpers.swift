import Foundation
import UIKit

/// A text of a website for one row: every control, format and separator character is written as `\u{HEX}`.
/// `keepsLines` leaves the line breaks and tabs of a text that has a box of its own, such as a message to sign.
func siteText(_ value: String, keepsLines: Bool = false) -> String {
    var shown = ""
    for scalar in value.unicodeScalars {
        switch scalar.properties.generalCategory {
        case .control where keepsLines && ["\n", "\r", "\t"].contains(scalar):
            shown.unicodeScalars.append(scalar)
        case .control, .format, .lineSeparator, .paragraphSeparator:
            shown += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
        default:
            shown.unicodeScalars.append(scalar)
        }
    }
    return shown
}

// swiftformat:disable all
extension String {
    static var returnKey: String { "\n" }

    var underlined: NSAttributedString {
        NSAttributedString(string: self, attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue])
    }

    func widthOfString(usingFont font: UIFont) -> CGFloat {
        let fontAttributes = [NSAttributedString.Key.font: font]
        let size = self.size(withAttributes: fontAttributes)
        return size.width
    }

    func heightOfString(usingFont font: UIFont) -> CGFloat {
        let fontAttributes = [NSAttributedString.Key.font: font]
        let size = self.size(withAttributes: fontAttributes)
        return size.height
    }

    func sizeOfString(usingFont font: UIFont) -> CGSize {
        let fontAttributes = [NSAttributedString.Key.font: font]
        let size = self.size(withAttributes: fontAttributes)
        return size
    }
    
    func height(withConstrainedWidth width: CGFloat, font: UIFont) -> CGFloat {
        let constraintRect = CGSize(width: width, height: .greatestFiniteMagnitude)
        let boundingBox = self.boundingRect(
            with: constraintRect,
            options: .usesLineFragmentOrigin,
            attributes: [NSAttributedString.Key.font: font],
            context: nil
        )
        
        return ceil(boundingBox.height)
    }
}

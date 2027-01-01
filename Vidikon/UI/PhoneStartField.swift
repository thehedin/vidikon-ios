import SwiftUI
import UIKit

/** Поле телефона с той же рамкой, что у `StartField`, и кареткой после маски. */
struct PhoneStartField: View {
    let label: String
    @Binding var text: String
    @State private var focused = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 8) {
                PhoneTextField(text: $text, focused: $focused, accessibilityLabel: label)
                    .frame(maxWidth: .infinity, minHeight: 22)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.white),
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(
                        focused ? VidikonPalette.primary : VidikonPalette.outline,
                        lineWidth: focused ? 1.5 : 1,
                    ),
            )
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(focused ? VidikonPalette.primary : VidikonPalette.onSurfaceVariant)
                .padding(.horizontal, 4)
                .background(Color.white)
                .offset(x: 8, y: -9)
        }
    }
}

private struct PhoneTextField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var accessibilityLabel: String

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.keyboardType = .phonePad
        field.font = .systemFont(ofSize: 16)
        field.textColor = UIColor(red: 0.122, green: 0.106, blue: 0.125, alpha: 1)
        field.tintColor = UIColor(red: 0.0, green: 0.627, blue: 0.878, alpha: 1)
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.smartInsertDeleteType = .no
        field.borderStyle = .none
        field.backgroundColor = .clear
        field.text = text
        field.accessibilityLabel = accessibilityLabel
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        field.accessibilityLabel = accessibilityLabel
        // Каретку здесь не трогаем: иначе тап по середине сразу сбрасывался бы в конец.
        if field.text != text {
            field.text = text
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: PhoneTextField

        init(parent: PhoneTextField) {
            self.parent = parent
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            parent.focused = true
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            parent.focused = false
        }

        func textField(
            _ textField: UITextField,
            shouldChangeCharactersIn range: NSRange,
            replacementString string: String,
        ) -> Bool {
            let current = textField.text ?? ""
            guard let swiftRange = Range(range, in: current) else { return false }
            let proposed = current.replacingCharacters(in: swiftRange, with: string)
            let proposedCursor = range.location + string.utf16.count
            let result = PhoneMask.apply(proposed: proposed, cursor: proposedCursor)
            textField.text = result.text
            setCursor(textField, offset: result.cursor)
            parent.text = result.text
            // UIKit после `return false` может вернуть прежний selectedRange.
            let expectedText = result.text
            let expectedCursor = result.cursor
            let staleCursor = min(proposedCursor, result.text.utf16.count)
            DispatchQueue.main.async { [weak textField] in
                guard let textField, textField.text == expectedText else { return }
                let current = textField.offset(
                    from: textField.beginningOfDocument,
                    to: textField.selectedTextRange?.start ?? textField.endOfDocument,
                )
                if current != expectedCursor && current == staleCursor {
                    self.setCursor(textField, offset: expectedCursor)
                }
            }
            return false
        }

        private func setCursor(_ textField: UITextField, offset: Int) {
            let length = (textField.text ?? "").utf16.count
            let clamped = min(max(offset, 0), length)
            guard let position = textField.position(from: textField.beginningOfDocument, offset: clamped) else {
                return
            }
            textField.selectedTextRange = textField.textRange(from: position, to: position)
        }
    }
}

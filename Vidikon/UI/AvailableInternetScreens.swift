import SwiftUI

struct AvailableInternetView: View {
    @EnvironmentObject private var model: VidikonModel

    var body: some View {
        let page = model.state.availableInternetPage ?? availableInternetFallbackPage()
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.state.availableInternetBusy && model.state.availableInternetPage == nil {
                    ProgressView()
                }
                ForEach(Array(page.descriptionParagraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                }
                if let url = page.gosuslugiUrl?.nilIfBlank {
                    Button {
                        VidikonLinks.open(url)
                    } label: {
                        Text("Госуслуги")
                            .foregroundStyle(VidikonPalette.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Госуслуги")
                }
                if let message = model.state.availableInternetMessage?.nilIfBlank {
                    Text(message).foregroundStyle(
                        model.state.availableInternetCompleted ? VidikonPalette.primary : VidikonPalette.error
                    )
                }
                Button {
                    model.cancelAvailableInternet()
                } label: {
                    Text(page.cancelLabel).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    model.connectAvailableInternet()
                } label: {
                    Text(page.connectLabel).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.state.availableInternetBusy)
            }
        }
    }
}

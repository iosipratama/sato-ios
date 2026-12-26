import SafariServices
import SwiftUI

extension View {
    /// Shows a web page over the app rather than leaving for the browser. For
    /// web pages only: App Store and mail links belong to `openURL`, and
    /// `SFSafariViewController` traps on anything that isn't http or https.
    func webPage(_ url: Binding<URL?>) -> some View {
        sheet(isPresented: Binding { url.wrappedValue != nil } set: { presented in
            if !presented { url.wrappedValue = nil }
        }) {
            if let page = url.wrappedValue {
                SafariView(url: page)
                    .ignoresSafeArea()
            }
        }
    }
}

/// UIKit because SwiftUI's own way to open a link in the app needs iOS 26.
private struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(.brand)
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

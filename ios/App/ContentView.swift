import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            Text("Stowaway Hunt")
                .navigationTitle("Stowaway Hunt")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { FeedbackButton() }
                }
        }
    }
}

#Preview {
    ContentView()
}

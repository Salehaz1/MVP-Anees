import SwiftUI

// Placeholder root view. Replaced by the real onboarding/navigation flow in later phases.
struct ContentView: View {
    var body: some View {
        VStack(spacing: 12) {
            Text("أنيس")
                .font(.largeTitle.bold())
            Text("تعلم العربية .. ممتع وسهل")
                .font(.subheadline)
        }
        .padding()
    }
}

#Preview {
    ContentView()
}

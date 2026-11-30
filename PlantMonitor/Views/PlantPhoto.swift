import SwiftUI

/// Shows a plant's photo: the user-added image if present, otherwise a leaf placeholder.
struct PlantPhoto: View {
    let profile: PlantProfile?
    var height: CGFloat
    var cornerRadius: CGFloat = 14

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }

    @ViewBuilder
    private var content: some View {
        if let data = profile?.photoData, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            placeholderBackground
            Image(systemName: "leaf.fill")
                .font(.system(size: min(height * 0.45, 34)))
                .foregroundStyle(.green.opacity(0.55))
        }
    }

    private var placeholderBackground: some View {
        Color(.systemGray6)
    }
}

import SwiftUI
import PhotosUI
import IPACore

struct ImageFileView: View {
    @EnvironmentObject var model: AppModel
    let url: URL

    @State private var image: UIImage?
    @State private var photo: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 16) {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: .infinity)
                Text("\(Int(image.size.width * image.scale)) × \(Int(image.size.height * image.scale)) px")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("This image cannot be previewed.")
            }
            PhotosPicker("Replace from Photos", selection: $photo, matching: .images)
                .buttonStyle(.borderedProminent)
                .disabled(image == nil || !["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased()))
        }
        .padding()
        .navigationTitle(url.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { image = UIImage(contentsOfFile: url.path) }
        .onChange(of: photo) { item in
            guard let item, let old = image else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                photo = nil
                guard let data, let new = UIImage(data: data) else { return }
                model.attempt { try replace(old, with: new) }
                image = UIImage(contentsOfFile: url.path)
            }
        }
    }

    /// Writes the new picture at the old file's pixel size and format.
    private func replace(_ old: UIImage, with new: UIImage) throws {
        let size = CGSize(width: old.size.width * old.scale, height: old.size.height * old.scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let result = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            new.draw(in: CGRect(origin: .zero, size: size))
        }
        let isPNG = url.pathExtension.lowercased() == "png"
        guard let data = isPNG ? result.pngData() : result.jpegData(compressionQuality: 0.95) else {
            throw IPAError("The image could not be encoded.")
        }
        try data.write(to: url, options: .atomic)
    }
}

import SwiftUI
import SwiftData
import PhotosUI

/// Create or edit a plant's care profile.
struct PlantEditView: View {
    let entityId: String
    let existing: PlantProfile?
    let fallbackName: String

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var displayName = ""
    @State private var species = ""
    @State private var idealMin: Double = 30
    @State private var idealMax: Double = 60
    @State private var lightNotes = ""
    @State private var wateringNotes = ""
    @State private var intervalDays = 7
    @State private var photoItem: PhotosPickerItem?
    @State private var photoData: Data?

    var body: some View {
        NavigationStack {
            Form {
                Section("Identity") {
                    TextField("Name", text: $displayName)
                    TextField("Species", text: $species)
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(photoData == nil ? "Add Photo" : "Change Photo", systemImage: "photo")
                    }
                    if let photoData, let image = UIImage(data: photoData) {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(height: 140).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                Section("Ideal moisture") {
                    VStack(alignment: .leading) {
                        Text("Min: \(Int(idealMin))%")
                        Slider(value: $idealMin, in: 0...100, step: 5)
                        Text("Max: \(Int(idealMax))%")
                        Slider(value: $idealMax, in: 0...100, step: 5)
                    }
                }
                Section("Watering") {
                    Stepper("Remind every \(intervalDays) days (0 = off)",
                            value: $intervalDays, in: 0...60)
                    TextField("Watering notes", text: $wateringNotes, axis: .vertical)
                    TextField("Light notes", text: $lightNotes, axis: .vertical)
                }
            }
            .navigationTitle(existing == nil ? "Add Profile" : "Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(displayName.isEmpty)
                }
            }
            .onAppear(perform: load)
            .onChange(of: photoItem) { _, item in
                Task { photoData = try? await item?.loadTransferable(type: Data.self) }
            }
        }
    }

    private func load() {
        if let existing {
            displayName = existing.displayName
            species = existing.species
            idealMin = existing.idealMin
            idealMax = existing.idealMax
            lightNotes = existing.lightNotes
            wateringNotes = existing.wateringNotes
            intervalDays = existing.wateringIntervalDays
            photoData = existing.photoData
        } else {
            displayName = fallbackName
        }
    }

    private func save() {
        let profile = existing ?? PlantProfile(entityId: entityId, displayName: displayName)
        profile.displayName = displayName
        profile.nameIsCustom = true
        profile.species = species
        profile.idealMin = min(idealMin, idealMax)
        profile.idealMax = max(idealMin, idealMax)
        profile.lightNotes = lightNotes
        profile.wateringNotes = wateringNotes
        profile.wateringIntervalDays = intervalDays
        profile.photoData = photoData
        if existing == nil { context.insert(profile) }
        try? context.save()
        // Keep the alert threshold and the reminder in step with what was just saved.
        AppSettings.plantMinimums[profile.entityId] = profile.idealMin
        profile.refreshWateringReminder()
        dismiss()
    }
}

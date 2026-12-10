import MLX

/// Kokoro's pronunciation library runs a small MLX network for words missing
/// from its dictionary. MLX defaults to the GPU, and iOS kills that from the
/// background, so every call into the voice goes through here.
func runningMLXOnCPU<T>(_ body: () async throws -> T) async rethrows -> T {
    try await Device.withDefaultDevice(.cpu, body)
}

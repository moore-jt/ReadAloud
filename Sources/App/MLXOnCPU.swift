import MLX

/// Kokoro's pronunciation library runs a small MLX network for words missing
/// from its dictionary. MLX defaults to the GPU, and iOS kills that from the
/// background, so every call into the voice goes through here.
func runningMLXOnCPU<T>(_ body: () async throws -> T) async rethrows -> T {
    // MLX on iOS cannot run compiled functions on the CPU (the network's GELU
    // is one) and crashes if asked to, so compiling is switched off.
    compile(enable: false)
    return try await Device.withDefaultDevice(.cpu, body)
}

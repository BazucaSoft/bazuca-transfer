// swift-tools-version: 6.2
import PackageDescription

let openssl = "/opt/homebrew/opt/openssl@3"

let package = Package(
    name: "BazucaTransfer",
    platforms: [.macOS(.v26)],
    targets: [
        .target(
            name: "CCurl",
            linkerSettings: [.linkedLibrary("curl")]
        ),
        // libssh2 1.11.1 (BSD licence, see Sources/CSSH2/libssh2/COPYING), built
        // against Homebrew's static OpenSSL so the app has no runtime dependencies.
        .target(
            name: "CSSH2",
            exclude: [
                "libssh2/COPYING",
                // Pulled in through #include by crypto.c / bcrypt_pbkdf.c, or other platforms.
                "libssh2/openssl.c", "libssh2/libgcrypt.c", "libssh2/mbedtls.c",
                "libssh2/os400qc3.c", "libssh2/wincng.c", "libssh2/blowfish.c", "libssh2/agent_win.c",
            ],
            cSettings: [
                .headerSearchPath("libssh2"),
                .headerSearchPath("include"),
                .define("HAVE_CONFIG_H"),
                .define("LIBSSH2_OPENSSL"),
                .define("LIBSSH2_HAVE_ZLIB"),
                .unsafeFlags(["-I\(openssl)/include", "-w"]),
            ],
            linkerSettings: [
                .unsafeFlags(["\(openssl)/lib/libcrypto.a"]),
                .linkedLibrary("z"),
            ]
        ),
        // Pólvora, the design system shared by the Bazuca Soft apps (Design/Polvora).
        .target(name: "BazucaDesign"),
        // Updates the app from its latest GitHub release (shared by the Bazuca apps too).
        .target(name: "BazucaUpdate", dependencies: ["BazucaDesign"]),
        .executableTarget(
            name: "BazucaTransfer",
            dependencies: ["CCurl", "CSSH2", "BazucaDesign", "BazucaUpdate"]
        ),
        .testTarget(
            name: "BazucaTransferTests",
            dependencies: ["BazucaTransfer", "BazucaUpdate"]
        ),
    ],
    swiftLanguageModes: [.v5]
)

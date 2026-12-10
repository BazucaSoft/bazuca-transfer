// swift-tools-version: 6.2
import PackageDescription

let openssl = "/opt/homebrew/opt/openssl@3"
// This folder: stripped from __FILE__ so released apps don't carry the build machine's paths.
let root = String(#filePath.dropLast("Package.swift".count))

let package = Package(
    name: "BazucaTransfer",
    platforms: [.macOS(.v26)],
    dependencies: [
        // Pólvora (the Bazuca Soft design system) and the updater, shared by the Bazuca apps.
        .package(url: "https://github.com/BazucaSoft/bazuca-kit.git", from: "1.0.1"),
    ],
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
                .unsafeFlags(["-I\(openssl)/include", "-w", "-fmacro-prefix-map=\(root)="]),
            ],
            linkerSettings: [
                .unsafeFlags(["\(openssl)/lib/libcrypto.a"]),
                .linkedLibrary("z"),
            ]
        ),
        .executableTarget(
            name: "BazucaTransfer",
            dependencies: [
                "CCurl", "CSSH2",
                .product(name: "BazucaDesign", package: "bazuca-kit"),
                .product(name: "BazucaUpdate", package: "bazuca-kit"),
            ]
        ),
        .testTarget(
            name: "BazucaTransferTests",
            dependencies: ["BazucaTransfer"]
        ),
    ],
    swiftLanguageModes: [.v5]
)

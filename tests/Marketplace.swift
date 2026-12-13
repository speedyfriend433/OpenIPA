// Force the Swift runtime to resolve an optional type from a weak import.
// This looks up type metadata only and never requests distributor data.
import MarketplaceKit
if #available(iOS 17.4, *) {
    print(String(reflecting: Optional<AppDistributor>.self))
}

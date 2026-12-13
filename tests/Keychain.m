// Standalone CI fixture. Never query existing items. Use a fresh identifier
// and remove only the synthetic item if the host accepts the write.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

int main(void) {
    @autoreleasepool {
        NSDictionary *identity = @{
            (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecAttrService: @"org.openipa.example.write-test",
            (__bridge id)kSecAttrAccount: NSUUID.UUID.UUIDString
        };
        NSMutableDictionary *item = identity.mutableCopy;
        item[(__bridge id)kSecValueData] = [@"test" dataUsingEncoding:NSUTF8StringEncoding];
        OSStatus result = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
        fprintf(stderr, "SecItemAdd status %d\n", (int)result);
        if (result == errSecSuccess) {
            return SecItemDelete((__bridge CFDictionaryRef)identity) == errSecSuccess ? 0 : 1;
        }
        if (result == errSecMissingEntitlement) {
            fprintf(stderr, "Keychain write failed with errSecMissingEntitlement\n");
            return 2;
        }
        return 3;
    }
}

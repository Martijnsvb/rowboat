#import "JFServerDiscovery.h"
#import "JFLog.h"
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <errno.h>

static const uint16_t kDiscoveryPort = 7359;

@implementation JFServerDiscovery

+ (void)discoverWithTimeout:(NSTimeInterval)timeout completion:(void (^)(NSArray *servers))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSMutableArray *servers = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        int fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (fd < 0) {
            JFLog(@"discovery: no socket (errno %d)", errno);
        } else {
            int yes = 1;
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, sizeof(yes));
            struct sockaddr_in to;
            memset(&to, 0, sizeof(to));
            to.sin_len = sizeof(to);
            to.sin_family = AF_INET;
            to.sin_port = htons(kDiscoveryPort);
            to.sin_addr.s_addr = htonl(INADDR_BROADCAST);
            const char *message = "Who is JellyfinServer?";
            ssize_t sent = sendto(fd, message, strlen(message), 0, (struct sockaddr *)&to, sizeof(to));
            if (sent < 0) {
                JFLog(@"discovery: broadcast failed (errno %d)", errno);
            }
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
            char buffer[4096];
            while (sent >= 0) {
                double left = [deadline timeIntervalSinceNow];
                if (left < 0.01) break;  // (a zero timeout would mean: wait forever)
                struct timeval wait = { (time_t)left, (suseconds_t)((left - floor(left)) * 1e6) };
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof(wait));
                ssize_t length = recv(fd, buffer, sizeof(buffer), 0);
                if (length < 0) break;  // timed out
                NSData *data = [NSData dataWithBytes:buffer length:(NSUInteger)length];
                NSDictionary *reply = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
                if (![reply isKindOfClass:[NSDictionary class]]) continue;
                NSString *address = reply[@"Address"], *serverId = reply[@"Id"];
                if (![address isKindOfClass:[NSString class]] || !address.length) continue;
                NSString *key = [serverId isKindOfClass:[NSString class]] ? serverId : address;
                if ([seen containsObject:key]) continue;
                [seen addObject:key];
                NSString *name = [reply[@"Name"] isKindOfClass:[NSString class]] ? reply[@"Name"] : address;
                [servers addObject:@{@"Name": name, @"Address": address, @"Id": key}];
                JFLogDebug(@"discovery: found %@ at %@", name, address);
            }
            close(fd);
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(servers); });
    });
}

@end

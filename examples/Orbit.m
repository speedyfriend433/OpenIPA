#import <objc/runtime.h>
#import <UIKit/UIKit.h>
#import <GameController/GameController.h>

extern int orbit_position(int score);
extern int orbit_increment(void);

@interface Orbit : UIViewController
@property(nonatomic,strong) UIButton *target;
@property(nonatomic,strong) UILabel *score;
@property(nonatomic) NSInteger hits;
@property(nonatomic) CGPoint start;
@end

@implementation Orbit
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:.035 green:.055 blue:.14 alpha:1];
    self.score = [UILabel new];
    self.score.textColor = UIColor.whiteColor;
    self.score.font = [UIFont boldSystemFontOfSize:24];
    self.score.textAlignment = NSTextAlignmentCenter;
    self.score.text = @"Orbit   /   Hit the star";
    [self.view addSubview:self.score];
    self.target = [UIButton buttonWithType:UIButtonTypeSystem];
    self.target.backgroundColor = UIColor.systemMintColor;
    self.target.layer.cornerRadius = 44;
    self.target.tintColor = UIColor.blackColor;
    [self.target setImage:[UIImage systemImageNamed:@"star.fill"] forState:UIControlStateNormal];
    self.target.accessibilityLabel = @"Star";
    [self.target addTarget:self action:@selector(hit) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.target];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize size = self.view.bounds.size;
    self.score.frame = CGRectMake(0, 44, size.width, 44);
    CGFloat x[] = {.5, .25, .75, .5, .75, .25};
    CGFloat y[] = {.5, .75, .25, .75, .75, .25};
    NSInteger i = orbit_position((int)self.hits);
    self.target.frame = CGRectMake(x[i]*size.width-44, y[i]*size.height-44, 88, 88);
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    self.start = [touches.anyObject locationInView:self.view];
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--test-controls"]) {
        self.view.window.windowScene.title = [NSString stringWithFormat:@"Miss %@, expected %@",
            NSStringFromCGPoint([touches.anyObject locationInView:self.view]),
            NSStringFromCGRect(self.target.frame)];
    }
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    CGPoint end = [touches.anyObject locationInView:self.view];
    if (end.x - self.start.x > 20 && fabs(end.y - self.start.y) < 10 &&
        [NSProcessInfo.processInfo.arguments containsObject:@"--test-controls"]) {
        self.view.window.windowScene.title = @"Stick moved";
    }
}
- (void)hit {
    self.hits += orbit_increment();
    self.score.text = [NSString stringWithFormat:@"Orbit   /   %ld stars", (long)self.hits];
    [self.view setNeedsLayout];
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--test-controls"]) {
        self.view.window.windowScene.title = self.score.text;
    }
}
@end

@interface Scene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic,strong) UIWindow *window;
@end
@implementation Scene
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [Orbit new];
    [self.window makeKeyAndVisible];
}
@end
@interface App : UIResponder <UIApplicationDelegate>
@end
@implementation App
- (UISceneConfiguration *)application:(UIApplication *)app configurationForConnectingSceneSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *config = [[UISceneConfiguration alloc] initWithName:@"Orbit" sessionRole:session.role];
    config.delegateClass = Scene.class;
    return config;
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--probe")) {
            if (orbit_position(7) != 1 || orbit_increment() != 1) return 1;
            printf("%s %s %s\n", class_getName(Orbit.superclass), class_getName(GCController.class),
                   NSBundle.mainBundle.bundleIdentifier.UTF8String);
            return 0;
        }
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(App.class));
    }
}

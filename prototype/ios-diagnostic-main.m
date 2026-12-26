#import <UIKit/UIKit.h>
#import <BedrockBootstrap/BedrockBootstrap.h>

@interface BIDiagnosticViewController : UIViewController
@property(nonatomic, strong) UILabel *frameworkValue;
@property(nonatomic, strong) UILabel *modCountValue;
@property(nonatomic, strong) UILabel *integrationValue;
@property(nonatomic, strong) UILabel *detailLabel;
@property(nonatomic, strong) UILabel *lifecycleValue;
@end

@implementation BIDiagnosticViewController

- (UILabel *)makeLabelWithText:(NSString *)text font:(UIFont *)font {
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.font = font;
    label.numberOfLines = 0;
    label.adjustsFontForContentSizeCategory = YES;
    return label;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UILabel *title = [self makeLabelWithText:@"Bedrock Bootstrap\n診断" font:[UIFont preferredFontForTextStyle:UIFontTextStyleLargeTitle]];
    title.font = [UIFont boldSystemFontOfSize:32];

    UILabel *subtitle = [self makeLabelWithText:@"これはBootstrap単体の診断アプリです。Minecraft本体には接続していません。" font:[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline]];

    UILabel *frameworkTitle = [self makeLabelWithText:@"Bootstrap Framework" font:[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline]];
    self.frameworkValue = [self makeLabelWithText:@"確認中…" font:[UIFont preferredFontForTextStyle:UIFontTextStyleBody]];

    UILabel *modsTitle = [self makeLabelWithText:@"有効なネイティブMOD" font:[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline]];
    self.modCountValue = [self makeLabelWithText:@"確認中…" font:[UIFont preferredFontForTextStyle:UIFontTextStyleBody]];

    UILabel *integrationTitle = [self makeLabelWithText:@"Minecraft接続" font:[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline]];
    self.integrationValue = [self makeLabelWithText:@"未接続（この診断IPAの対象外）" font:[UIFont preferredFontForTextStyle:UIFontTextStyleBody]];

    self.lifecycleValue = [self makeLabelWithText:@"テストMOD: 起動時ロード待機中" font:[UIFont preferredFontForTextStyle:UIFontTextStyleBody]];

    self.detailLabel = [self makeLabelWithText:@"この診断アプリはMinecraftとは独立しています。テストMODのFrameworkロードとコールバックだけを検証します。" font:[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote]];
    self.detailLabel.textColor = [UIColor secondaryLabelColor];

    UIButton *disable = [UIButton buttonWithType:UIButtonTypeSystem];
    disable.translatesAutoresizingMaskIntoConstraints = NO;
    [disable setTitle:@"テストMODを停止" forState:UIControlStateNormal];
    [disable addTarget:self action:@selector(disableTestMod) forControlEvents:UIControlEventTouchUpInside];

    UIButton *reload = [UIButton buttonWithType:UIButtonTypeSystem];
    reload.translatesAutoresizingMaskIntoConstraints = NO;
    [reload setTitle:@"テストMODを再読み込み" forState:UIControlStateNormal];
    [reload addTarget:self action:@selector(reloadTestMod) forControlEvents:UIControlEventTouchUpInside];

    UIButton *refresh = [UIButton buttonWithType:UIButtonTypeSystem];
    refresh.translatesAutoresizingMaskIntoConstraints = NO;
    [refresh setTitle:@"状態を再確認" forState:UIControlStateNormal];
    [refresh addTarget:self action:@selector(refreshStatus) forControlEvents:UIControlEventTouchUpInside];
    refresh.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        title, subtitle, [self spacer:8],
        frameworkTitle, self.frameworkValue, [self spacer:8],
        modsTitle, self.modCountValue, [self spacer:8],
        integrationTitle, self.integrationValue, [self spacer:8],
        self.detailLabel, refresh
    ]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 10;

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    [self.view addSubview:scroll];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:24],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:24],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-24]
    ]];

    [self refreshStatus];
    [NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(refreshStatus) userInfo:nil repeats:YES];
}

- (UIView *)spacer:(CGFloat)height {
    UIView *view = [[UIView alloc] init];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [view.heightAnchor constraintEqualToConstant:height].active = YES;
    return view;
}

- (void)refreshStatus {
    uint32_t count = BIModBootstrapLoadedCount();
    self.frameworkValue.text = @"組み込みFrameworkからAPI応答あり";
    self.frameworkValue.textColor = [UIColor systemGreenColor];
    self.modCountValue.text = [NSString stringWithFormat:@"%u 件", count];
    self.integrationValue.text = @"未接続（Minecraft側の改変・起動は行っていません）";
    self.detailLabel.text = count == 0
        ? @"BootstrapのAPI呼び出しは成功しました。現在、有効なMODは0件です。テストMODを同梱していないため、これは正常な初期状態です。"
        : @"Bootstrapが有効なMODを認識しています。MinecraftのゲームAPIやフックが動作していることを示すものではありません。";
}

@end

@interface BIDiagnosticAppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation BIDiagnosticAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    (void)application;
    (void)launchOptions;
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController = [[BIDiagnosticViewController alloc] init];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([BIDiagnosticAppDelegate class]));
    }
}

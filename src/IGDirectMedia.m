#import "IGDirectMedia.h"
#import "IGDirectExtras.h"
#import "IGErrorText.h"
#import "IGSession.h"
#import "IGTheme.h"
#import <AVFoundation/AVFoundation.h>

static NSURL *TemporaryClip(NSString *extension) {
    NSString *name = [[NSUUID UUID].UUIDString stringByAppendingPathExtension:extension];
    return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
}

static NSError *MovieError(NSString *message) {
    return [NSError errorWithDomain:@"IGDirectMedia" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}

@interface IGDirectMedia () <AVAudioRecorderDelegate>
@property (nonatomic, strong) AVAudioRecorder *recorder;
@property (nonatomic, strong) NSTimer *meter;
@property (nonatomic, strong) NSMutableArray *samples;
@property (nonatomic, strong) UILabel *status;
@property (nonatomic, strong) UIButton *record;
@property (nonatomic, strong) UIButton *cancel;
@property (nonatomic, copy) NSString *previousCategory;
@property (nonatomic, copy) NSString *viewer;
@property (nonatomic) BOOL ready;
@end

@implementation IGDirectMedia
- (UIButton *)button:(NSString *)title offset:(CGFloat)offset action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(10, self.view.bounds.size.height/2 + offset, self.view.bounds.size.width-20, 48);
    button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[IGTheme accentColor] forState:UIControlStateNormal];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.viewer = [IGSession sharedSession].dsUserId;
    self.view.backgroundColor = [IGTheme backgroundColor];
    self.status = [[UILabel alloc] initWithFrame:CGRectMake(12, self.view.bounds.size.height/2-108,
                                                            self.view.bounds.size.width-24, 96)];
    self.status.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    self.status.numberOfLines = 0;
    self.status.backgroundColor = [UIColor clearColor];
    self.status.textColor = [IGTheme textPrimaryColor];
    self.status.textAlignment = NSTextAlignmentCenter;
    self.status.text = @"Голосовое сообщение\nДо 60 секунд";
    [self.view addSubview:self.status];
    self.record = [self button:@"Начать запись" offset:0 action:@selector(recordTapped)];
    self.cancel = [self button:@"Отмена" offset:54 action:@selector(cancelTapped)];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(inactive:)
        name:UIApplicationWillResignActiveNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self discard];
}

- (void)inactive:(NSNotification *)note {
    if (self.recorder && !self.ready) {
        [self discard];
        self.status.text = @"Запись прервана";
    }
}

- (void)restoreAudio {
    [self.meter invalidate];
    self.meter = nil;
    if (!self.previousCategory) return;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    [session setActive:NO error:nil];
    [session setCategory:self.previousCategory error:nil];
    self.previousCategory = nil;
}

- (void)discard {
    self.recorder.delegate = nil;
    [self.recorder stop];
    [self.recorder deleteRecording];
    self.recorder = nil;
    [self restoreAudio];
    self.ready = NO;
    self.record.enabled = YES;
    [self.record setTitle:@"Начать запись" forState:UIControlStateNormal];
}

- (void)cancelTapped {
    [self discard];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)recordTapped {
    if (self.ready) {
        NSData *bytes = [NSData dataWithContentsOfURL:self.recorder.url];
        if (!bytes.length || ![self.viewer isEqual:[IGSession sharedSession].dsUserId]) {
            [self discard];
            self.status.text = @"Запись недоступна";
            return;
        }
        self.status.text = @"Отправляю…";
        self.cancel.enabled = self.record.enabled = NO;
        [[IGAPIClient sharedClient] directUpload:bytes thread:self.thread metadata:nil waveform:self.samples
            completion:^(NSError *error) {
            self.cancel.enabled = self.record.enabled = YES;
            if (error) { self.status.text = IGLocalizedErrorText(error); return; }
            [self discard];
            [self dismissViewControllerAnimated:YES completion:^{ if (self.finished) self.finished(nil); }];
        }];
    } else if (self.recorder) {
        self.record.enabled = NO;
        [self.recorder stop];
    } else {
        AVAudioSession *session = [AVAudioSession sharedInstance];
        if ([session respondsToSelector:@selector(requestRecordPermission:)]) {
            self.record.enabled = NO;
            [session requestRecordPermission:^(BOOL granted) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    self.record.enabled = YES;
                    if (granted) [self startRecording];
                    else self.status.text = @"Разрешите доступ к микрофону в настройках";
                });
            }];
        } else [self startRecording];
    }
}

- (void)startRecording {
    if (!self.view.window || self.isBeingDismissed ||
        [UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    self.previousCategory = session.category;
    NSDictionary *settings = @{AVFormatIDKey:@(kAudioFormatMPEG4AAC), AVSampleRateKey:@44100,
                               AVNumberOfChannelsKey:@1, AVEncoderBitRateKey:@64000};
    if ([session setCategory:AVAudioSessionCategoryRecord error:nil] && [session setActive:YES error:nil]) {
        self.recorder = [[AVAudioRecorder alloc] initWithURL:TemporaryClip(@"m4a") settings:settings error:nil];
        self.recorder.delegate = self;
        self.recorder.meteringEnabled = YES;
    }
    if (![self.recorder recordForDuration:60]) {
        [self discard];
        self.status.text = @"Микрофон недоступен";
        return;
    }
    self.samples = [NSMutableArray array];
    [self.record setTitle:@"Остановить" forState:UIControlStateNormal];
    self.meter = [NSTimer scheduledTimerWithTimeInterval:0.1 target:self selector:@selector(sample:) userInfo:nil repeats:YES];
}

- (void)sample:(NSTimer *)timer {
    [self.recorder updateMeters];
    float level = [self.recorder averagePowerForChannel:0];
    [self.samples addObject:@(MAX(0.0f, MIN(1.0f, (level + 60)/60)))];
    self.status.text = [NSString stringWithFormat:@"Запись: %.1f с", self.recorder.currentTime];
}

- (void)audioRecorderEncodeErrorDidOccur:(AVAudioRecorder *)recorder error:(NSError *)error {
    [self audioRecorderDidFinishRecording:recorder successfully:NO];
}

- (void)audioRecorderDidFinishRecording:(AVAudioRecorder *)recorder successfully:(BOOL)flag {
    if (recorder != self.recorder) return;
    [self restoreAudio];
    self.record.enabled = YES;
    if (!flag || self.samples.count < 5) {
        [self discard];
        self.status.text = @"Не удалось записать сообщение. Попробуйте ещё раз.";
        return;
    }
    self.ready = YES;
    self.status.text = @"Запись готова";
    [self.record setTitle:@"Отправить" forState:UIControlStateNormal];
}

+ (void)sendMovie:(NSURL *)url thread:(NSString *)thread completion:(void (^)(NSError *))done {
    NSString *viewer = [IGSession sharedSession].dsUserId;
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    double duration = CMTimeGetSeconds(asset.duration);
    if (!isfinite(duration) || duration <= 0 || duration > 60 || ![asset tracksWithMediaType:AVMediaTypeVideo].count) {
        done(MovieError(@"Выберите видео до 60 секунд")); return;
    }
    AVAssetExportSession *export = [[AVAssetExportSession alloc] initWithAsset:asset presetName:AVAssetExportPresetMediumQuality];
    if (![export.supportedFileTypes containsObject:AVFileTypeMPEG4]) {
        done(MovieError(@"Не удалось подготовить MP4")); return;
    }
    NSURL *output = TemporaryClip(@"mp4");
    export.outputURL = output;
    export.outputFileType = AVFileTypeMPEG4;
    [export exportAsynchronouslyWithCompletionHandler:^{
        NSFileManager *files = [NSFileManager defaultManager];
        unsigned long long size = [[files attributesOfItemAtPath:output.path error:nil] fileSize];
        NSData *bytes = nil;
        NSDictionary *metadata = nil;
        if (export.status == AVAssetExportSessionStatusCompleted && size && size <= 12*1024*1024) {
            AVURLAsset *clip = [AVURLAsset URLAssetWithURL:output options:nil];
            AVAssetTrack *track = [[clip tracksWithMediaType:AVMediaTypeVideo] lastObject];
            double seconds = CMTimeGetSeconds(clip.duration);
            if (track && isfinite(seconds) && seconds > 0) {
                CGSize dimensions = CGSizeApplyAffineTransform(track.naturalSize,track.preferredTransform);
                NSNumber *width = @((NSInteger)fabs(dimensions.width)), *height = @((NSInteger)fabs(dimensions.height));
                NSDictionary *transform = @{@"width":width.stringValue, @"height":height.stringValue,
                    @"x_transform":@"0", @"y_transform":@"0", @"zoom":@"1.0", @"rotation":@"0.0", @"background_coverage":@"0.0"};
                NSData *json = [NSJSONSerialization dataWithJSONObject:transform options:0 error:nil];
                metadata = @{@"media_transformation_info":[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding],
                    @"length":@(seconds), @"extra":@{@"source_width":width, @"source_height":height},
                    @"clips":@[@{@"length":@(seconds), @"source_type":@"3", @"camera_position":@"back"}]};
                bytes = [NSData dataWithContentsOfURL:output];
            }
        }
        [files removeItemAtURL:output error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!bytes.length || ![viewer isEqual:[IGSession sharedSession].dsUserId]) {
                done(MovieError(size > 12*1024*1024 ? @"Видео больше 12 МБ" : @"Не удалось подготовить видео"));
                return;
            }
            [[IGAPIClient sharedClient] directUpload:bytes thread:thread metadata:metadata waveform:nil completion:done];
        });
    }];
}
@end

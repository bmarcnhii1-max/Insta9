#import "IGErrorText.h"
#import "IGAPIClient.h"

NSString *IGLocalizedErrorText(NSError *error) {
    if (!error) return @"";
    NSString *kind = error.userInfo[IGErrorKindKey] ?: @"";
    NSDictionary *byKind = @{
        @"network": @"Нет сети или сервер недоступен. Проверь интернет и попробуй ещё раз",
        @"rate_limited": @"Instagram временно ограничил запросы. Подожди минуту и попробуй ещё раз",
        @"checkpoint": @"Instagram требует проверку аккаунта. Зайди в официальный Instagram на телефоне, подтверди вход и попробуй снова",
        @"two_factor": @"Нужен код подтверждения (приложение-аутентификатор или СМС)",
        @"login_required": @"Сессия истекла. Войди ещё раз",
        @"bad_password": @"Неверный логин или пароль",
        @"challenge": @"Instagram требует дополнительную проверку аккаунта",
    };
    NSString *mapped = byKind[kind];
    if (mapped) return mapped;
    NSString *message = error.localizedDescription;
    if ([message length] > 0 && [message rangeOfString:@"went wrong" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return @"Сервер временно отклонил запрос. Подожди немного и попробуй ещё раз";
    }
    return [message length] > 0 ? message : @"Ошибка Instagram";
}

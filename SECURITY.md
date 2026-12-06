# Security

**English** · [Русский](#безопасность-ru)

FaceUnlock stores your macOS login password (in the Keychain) and types it on the lock screen, so we
take security bugs seriously.

## Threat model

FaceUnlock is **a convenience, not a Touch ID replacement**. A regular 2D camera can't see depth, so a
high-quality video of a face or a mask could in theory pass the check. Don't use FaceUnlock on a Mac
where that is unacceptable.

What counts as a vulnerability:

- the password can be obtained from the Keychain, files, the log or memory without the user's rights;
- the password is typed somewhere other than the secure `loginwindow` field (for example, another window);
- unlocking happens without an enrolled person's face while liveness checks are on;
- the lockout after failed attempts can be bypassed;
- face templates can be decrypted without the Keychain key.

## Reporting

Please **don't open a public issue**. Use a
[private vulnerability report](../../security/advisories/new) on GitHub and include steps to
reproduce, the FaceUnlock version and the macOS version.

---

<a id="безопасность-ru"></a>
# Безопасность

FaceUnlock хранит пароль входа в macOS (в Keychain) и вводит его на экране блокировки, поэтому к
ошибкам безопасности мы относимся серьёзно.

FaceUnlock — **удобство, а не замена Touch ID**: обычная 2D-камера не видит глубину, и качественное
видео лица или маска теоретически могут пройти проверку.

Уязвимостью считается: доступ к паролю без прав пользователя; ввод пароля не в защищённое поле
`loginwindow`; разблокировка без лица зарегистрированного человека при включённых проверках живости;
обход блокировки после неудачных попыток; расшифровка шаблонов лиц без ключа из Keychain.

Пожалуйста, **не открывайте публичный issue**: используйте
[приватное сообщение об уязвимости](../../security/advisories/new). Опишите шаги воспроизведения,
версию FaceUnlock и macOS.

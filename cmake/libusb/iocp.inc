/* SDR Next, 2026-12-17. Modification to windows_common.c, LGPL-2.1-or-later. */
{
    char mode[2];
    DWORD length = GetEnvironmentVariableA("SDR_IOCP_MODE", mode, sizeof(mode));
    BOOL boost = (!length && GetLastError() == ERROR_ENVVAR_NOT_FOUND) ||
        (length == 1 && mode[0] == 'B');
    HANDLE thread = GetCurrentThread();
    int initial = GetThreadPriority(thread);
    BOOL ok = !boost || SetThreadPriority(thread, THREAD_PRIORITY_ABOVE_NORMAL);
    DWORD error = ok ? 0 : GetLastError();

    fprintf(stderr, "SDR_IOCP mode=%c tid=%lu ok=%d initial=%d current=%d error=%lu\n",
        boost ? 'B' : 'A', GetCurrentThreadId(), ok, initial, GetThreadPriority(thread), error);
}

extern void setKeepCAFs(void);

__attribute__((constructor)) static void keep_cafs(void) {
    setKeepCAFs();
}

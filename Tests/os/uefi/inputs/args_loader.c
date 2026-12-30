/* A UEFI loader that is not the Shell (args_x86_64.k): starts \args.efi from
 * its own volume once per LoadOptions, and prints the case before each. */
#include <Uefi.h>
#include <Protocol/DevicePath.h>
#include <Protocol/LoadedImage.h>

extern void *os_uefi_image;
extern void *os_uefi_system_table;

static const CHAR16 text[]   = u"one \"two three\" \"\" café a^\"b ^^x 😀";
static const UINT8  binary[] = {1, 0, 0, 0, 'a', 0, 0, 0};
static const CHAR16 cut[]    = u"seen unseen"; /* given 4 units, no terminator */
static const CHAR16 lone[]   = {'a', 0xD800, 'b', 0};
static const CHAR16 lined[]  = u"x y\r\n";
static const CHAR16 broken[] = u"x\ny";

static const struct {
    const CHAR16 *name;
    const void   *options;
    UINT32        size;
} cases[] = {
    {u"text", text, sizeof text},
    {u"none", 0, 0},
    {u"empty", u"", 2},
    {u"binary", binary, sizeof binary},
    {u"odd", text, 5},
    {u"unterminated", cut, 8},
    {u"surrogate", lone, sizeof lone},
    {u"line end", lined, sizeof lined},
    {u"two lines", broken, sizeof broken},
};

int args_loader(void) {
    EFI_SYSTEM_TABLE          *st     = os_uefi_system_table;
    EFI_BOOT_SERVICES         *bs     = st->BootServices;
    EFI_GUID                   loaded = EFI_LOADED_IMAGE_PROTOCOL_GUID;
    EFI_GUID                   paths  = EFI_DEVICE_PATH_PROTOCOL_GUID;
    EFI_LOADED_IMAGE_PROTOCOL *self   = 0;
    const UINT8               *disk   = 0;
    static UINT8               path[512];
    static const CHAR16        file[] = u"\\args.efi";

    if (bs->HandleProtocol(os_uefi_image, &loaded, (void **)&self)
        || bs->HandleProtocol(self->DeviceHandle, &paths, (void **)&disk)) {
        return 1;
    }
    /* the volume's device path, then a file path node and the end node */
    UINTN n = 0;
    while (disk[n] != 0x7F) {
        n += disk[n + 2] | disk[n + 3] << 8;
    }
    bs->CopyMem(path, (void *)disk, n);
    path[n]     = 4;
    path[n + 1] = 4;
    path[n + 2] = 4 + sizeof file;
    path[n + 3] = 0;
    bs->CopyMem(path + n + 4, (void *)file, sizeof file);
    n += 4 + sizeof file;
    path[n]     = 0x7F;
    path[n + 1] = 0xFF;
    path[n + 2] = 4;
    path[n + 3] = 0;

    for (UINTN i = 0; i < sizeof cases / sizeof *cases; ++i) {
        EFI_HANDLE                 child = 0;
        EFI_LOADED_IMAGE_PROTOCOL *li    = 0;
        if (bs->LoadImage(FALSE, os_uefi_image, (EFI_DEVICE_PATH_PROTOCOL *)path, 0, 0, &child)
            || bs->HandleProtocol(child, &loaded, (void **)&li)) {
            return 2;
        }
        li->LoadOptions     = (void *)cases[i].options;
        li->LoadOptionsSize = cases[i].size;
        st->ConOut->OutputString(st->ConOut, u"case ");
        st->ConOut->OutputString(st->ConOut, (CHAR16 *)cases[i].name);
        st->ConOut->OutputString(st->ConOut, u"\r\n");
        bs->StartImage(child, 0, 0);
    }
    return 0;
}

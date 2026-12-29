// Folder stack entries: path normalization, deduplication, background
// display-name/icon loading and Explorer window reuse or launch.

#include "shell/folder_stacks.h"

#include "shell/jump_list.h"
#include "shell/shell_icon.h"
#include "shell/shell_launch.h"
#include "win32_path.h"

#include <objbase.h>
#include <ole2.h>
#include <shlobj.h>
#include <shobjidl.h>

#include <winrt/base.h>

#include <algorithm>
#include <cwctype>
#include <string_view>
#include <unordered_set>

namespace jinc {

namespace {

bool IsWhitespace(wchar_t ch) { return ch == L' ' || ch == L'\t' || ch == L'\r' || ch == L'\n' || ch == L'\v' || ch == L'\f'; }

bool IsSlash(wchar_t ch) { return ch == L'\\' || ch == L'/'; }

bool IsExtendedNamespacePath(std::wstring_view path) { return path.starts_with(L"\\\\?\\") || path.starts_with(L"\\\\.\\"); }

bool HasTrailingDotOrSpaceComponent(std::wstring_view path)
{
    size_t start = 0;
    while (start < path.size()) {
        const size_t slash = path.find(L'\\', start);
        const size_t end = slash == std::wstring_view::npos ? path.size() : slash;
        if (end > start) {
            const wchar_t last = path[end - 1];
            if (last == L'.' || last == L' ')
                return true;
        }
        if (slash == std::wstring_view::npos)
            break;
        start = slash + 1;
    }
    return false;
}

bool CanStripExtendedPrefix(std::wstring_view candidate)
{
    return !candidate.empty() && candidate.size() < MAX_PATH && !HasTrailingDotOrSpaceComponent(candidate);
}

bool IsRootSlash(const std::wstring& path)
{
    if (path.size() == 1)
        return IsSlash(path[0]);
    if (path.size() == 2)
        return path[0] == L'\\' && path[1] == L'\\';
    if (path.size() == 3)
        return std::iswalpha(static_cast<wint_t>(path[0])) != 0 && path[1] == L':' && IsSlash(path[2]);
    if (path.size() == 7 && IsExtendedNamespacePath(path))
        return std::iswalpha(static_cast<wint_t>(path[4])) != 0 && path[5] == L':' && path[6] == L'\\';
    return false;
}

std::wstring DedupeKey(std::wstring path)
{
    if (!IsExtendedNamespacePath(path)) {
        for (wchar_t& ch : path) {
            if (ch == L'/')
                ch = L'\\';
        }
    }
    return FoldCase(path);
}

std::wstring FallbackFolderName(const std::wstring& path)
{
    const bool extended = IsExtendedNamespacePath(path);
    size_t end = path.size();
    while (end > 0 && (path[end - 1] == L'\\' || (!extended && path[end - 1] == L'/')))
        --end;
    if (end == 0)
        return path;
    const size_t slash = path.find_last_of(extended ? L"\\" : L"\\/", end - 1);
    if (slash == std::wstring::npos || slash + 1 >= end)
        return path;
    return path.substr(slash + 1, end - (slash + 1));
}

std::wstring FileNameStem(const std::wstring& path)
{
    const size_t slash = path.find_last_of(L"\\/");
    const size_t start = slash == std::wstring::npos ? 0 : slash + 1;
    const size_t dot = path.find_last_of(L'.');
    const size_t end = (dot != std::wstring::npos && dot > start) ? dot : path.size();
    return path.substr(start, end - start);
}

std::wstring TrimAscii(std::wstring path)
{
    size_t start = 0;
    while (start < path.size() && IsWhitespace(path[start]))
        ++start;
    size_t end = path.size();
    while (end > start && IsWhitespace(path[end - 1]))
        --end;
    if (start > 0 || end < path.size())
        path = path.substr(start, end - start);
    return path;
}

std::wstring NormalizeEntryPath(std::wstring path, bool isFolder)
{
    if (isFolder)
        return NormalizeFolderPath(std::move(path));
    return IsExtendedNamespacePath(path) ? path : TrimAscii(std::move(path));
}

std::vector<std::wstring> DedupePaths(std::vector<std::wstring> paths, size_t maxCount, bool isFolder)
{
    std::vector<std::wstring> out;
    if (maxCount == 0)
        return out;
    out.reserve(std::min(paths.size(), maxCount));
    std::unordered_set<std::wstring> seen;
    for (auto& raw : paths) {
        std::wstring norm = NormalizeEntryPath(std::move(raw), isFolder);
        if (norm.empty())
            continue;
        if (seen.insert(DedupeKey(norm)).second) {
            out.push_back(std::move(norm));
            if (out.size() >= maxCount)
                break;
        }
    }
    return out;
}

struct StaComScope {
    bool owned = false;
    StaComScope() : owned(SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) {}
    ~StaComScope()
    {
        if (owned)
            CoUninitialize();
    }
    StaComScope(const StaComScope&) = delete;
    StaComScope& operator=(const StaComScope&) = delete;
};

bool IsImageFile(const std::wstring& path)
{
    const size_t dot = path.find_last_of(L'.');
    const size_t slash = path.find_last_of(L"\\/");
    if (dot == std::wstring::npos || (slash != std::wstring::npos && dot < slash))
        return false;
    const wchar_t* ext = path.c_str() + dot;
    static constexpr const wchar_t* kImageExts[] = {
        L".png", L".jpg", L".jpeg", L".bmp", L".gif", L".webp", L".ico", L".tif", L".tiff", L".heic", L".avif",
    };
    return std::ranges::any_of(kImageExts, [ext](const wchar_t* e) { return _wcsicmp(ext, e) == 0; });
}

StackFolder ResolveEntry(const std::wstring& path, int iconPx, bool isFile)
{
    StackFolder entry;
    entry.path = path;
    const std::wstring friendly = ShellFriendlyPath(path);
    const std::wstring& target = friendly.empty() ? path : friendly;
    if (IsRemotePath(target)) {
        entry.isFile = isFile;
        const std::wstring fallback = isFile ? FileNameStem(target) : FallbackFolderName(target);
        entry.name = fallback.empty() ? target : fallback;
        return entry;
    }

    const DWORD attrs = GetFileAttributesW(target.c_str());
    if (attrs != INVALID_FILE_ATTRIBUTES)
        isFile = (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
    entry.isFile = isFile;
    const std::wstring fallback = isFile ? FileNameStem(target) : FallbackFolderName(target);

    winrt::com_ptr<IShellItem> item;
    if (FAILED(SHCreateItemFromParsingName(target.c_str(), nullptr, IID_PPV_ARGS(item.put()))) || !item) {
        entry.name = fallback.empty() ? target : fallback;
        entry.missing = true;
        return entry;
    }

    if (isFile) {
        entry.name = fallback.empty() ? FallbackFolderName(target) : fallback;
    } else {
        PWSTR display = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_NORMALDISPLAY, &display)) && display && *display)
            entry.name = display;
        else
            entry.name = fallback;
        CoTaskMemFree(display);
    }

    if (!isFile || !IsImageFile(target) || !LoadShellImage(target, iconPx, entry.icon, true))
        LoadShellImage(target, iconPx, entry.icon, false);
    return entry;
}

// Use the shell's folder verb for local directories. Explorer handles reuse without
// walking every browser tab through out-of-process COM calls on each click.
bool OpenLocalDirectory(const std::wstring& path)
{
    const auto target = ShellFriendlyPath(path);
    if (target.size() < 3 || target[1] != L':' || target[2] != L'\\' || IsRemotePath(target))
        return false;
    const DWORD attrs = GetFileAttributesW(target.c_str());
    if (attrs == INVALID_FILE_ATTRIBUTES || !(attrs & FILE_ATTRIBUTE_DIRECTORY))
        return false;
    LaunchRequest req;
    req.target = target;
    req.kind = LaunchTargetKind::Folder;
    req.verb = L"open";
    req.noAsync = true;
    // A timeout means it may already have opened. Never launch twice.
    return ShellLaunch(req).outcome != LaunchOutcome::Failed;
}

// A new File Explorer window on `path`, without waiting on Explorer: the new explorer.exe hands the
// folder to the running shell and leaves.
void LaunchExplorer(const std::wstring& path)
{
    const std::wstring arg = FormatExplorerFolderArg(path);
    if (arg.empty())
        return;
    LaunchRequest req;
    req.target = L"explorer.exe";
    req.parameters = arg;
    req.verb = L"open";
    req.kind = LaunchTargetKind::Folder;
    req.privilege = LaunchPrivilege::ShellDefault;
    ShellLaunch(req);
}

void OpenFile(const std::wstring& path)
{
    LaunchRequest req;
    req.target = path;
    req.verb = L"open";
    req.kind = LaunchTargetKind::Document;
    req.privilege = LaunchPrivilege::ShellDefault;
    req.noAsync = !IsRemotePath(path);
    ShellLaunch(req);
}

} // namespace

std::wstring NormalizeFolderPath(std::wstring path)
{
    if (IsExtendedNamespacePath(path)) {
        while (!path.empty() && path.back() == L'\\' && !IsRootSlash(path))
            path.pop_back();
        return path;
    }
    path = TrimAscii(std::move(path));
    while (!path.empty() && IsSlash(path.back()) && !IsRootSlash(path))
        path.pop_back();
    return path;
}

std::wstring ShellFriendlyPath(const std::wstring& path)
{
    std::wstring out = NormalizeFolderPath(path);
    if (out.empty())
        return {};
    if (!IsExtendedNamespacePath(out)) {
        for (wchar_t& ch : out) {
            if (ch == L'/')
                ch = L'\\';
        }
    }
    if (out.size() >= 7 && out.starts_with(L"\\\\?\\") && std::iswalpha(static_cast<wint_t>(out[4])) != 0 && out[5] == L':' && out[6] == L'\\') {
        const std::wstring candidate = out.substr(4);
        return CanStripExtendedPrefix(candidate) ? candidate : out;
    }
    if (out.size() > 8 && out.starts_with(L"\\\\?\\") && _wcsnicmp(out.c_str() + 4, L"UNC\\", 4) == 0 && out[8] != L'\\' &&
        out.find(L'\\', 8) != std::wstring::npos) {
        const std::wstring candidate = L"\\\\" + out.substr(8);
        return CanStripExtendedPrefix(candidate) ? candidate : out;
    }
    return out;
}

std::wstring FormatExplorerFolderArg(const std::wstring& path)
{
    std::wstring friendly = ShellFriendlyPath(path);
    if (friendly.empty())
        return {};
    // Explorer treats doubled root backslashes ("D:\\") as invalid and falls back to Documents;
    // drive roots have no spaces or commas, so pass them unquoted (D:\).
    if (friendly.back() == L'\\' && !std::ranges::any_of(friendly, [](wchar_t c) { return IsWhitespace(c) || c == L'"' || c == L','; }))
        return friendly;
    return L"\"" + friendly + L"\"";
}

std::vector<std::wstring> DedupeFolders(std::vector<std::wstring> paths, size_t maxCount) { return DedupePaths(std::move(paths), maxCount, true); }

FolderStackModel::FolderStackModel(HWND notify, UINT msg) : notify_(notify), msg_(msg) {}

FolderStackModel::~FolderStackModel()
{
    {
        std::lock_guard g(mutex_);
        stop_ = true;
    }
    cv_.notify_all();
    if (thread_.joinable())
        thread_.join();
}

void FolderStackModel::SetFolders(std::vector<std::wstring> folders, std::vector<std::wstring> files, int iconPx)
{
    std::vector<std::wstring> normFolders = DedupePaths(std::move(folders), 32, true);
    std::vector<std::wstring> normFiles = DedupePaths(std::move(files), 32, false);
    const int clampedPx = std::clamp(iconPx, 8, 512);
    {
        std::lock_guard g(mutex_);
        pendingFolders_ = std::move(normFolders);
        pendingFiles_ = std::move(normFiles);
        pendingIconPx_ = clampedPx;
        ++pendingGen_;
        if (!thread_.joinable()) {
            if (pendingFolders_.empty() && pendingFiles_.empty()) {
                resolvedGen_ = pendingGen_;
                return;
            }
            thread_ = std::thread(&FolderStackModel::Worker, this);
        }
    }
    cv_.notify_one();
}

std::vector<StackFolder> FolderStackModel::Snapshot() const
{
    std::lock_guard g(mutex_);
    return snapshot_;
}

std::vector<StackFolder> FolderStackModel::SnapshotForOpen() const
{
    View view;
    std::vector<StackFolder> result;
    ReadView(view, 64, result);
    return result;
}

bool FolderStackModel::ReadView(View& view, size_t limit, std::vector<StackFolder>& result) const
{
    std::lock_guard g(mutex_);
    const bool ready = pendingGen_ == resolvedGen_;
    if (view.valid && view.generation == pendingGen_ && view.limit == limit && view.resolved == ready)
        return false;
    view = {pendingGen_, limit, ready, true};
    // Keep at least two entries until the caller has distinguished a single shortcut.
    limit = std::max<size_t>(2, limit);
    if (ready) {
        result.assign(snapshot_.begin(), snapshot_.begin() + std::min(limit, snapshot_.size()));
        return true;
    }
    result.clear();
    result.reserve(std::min(limit, pendingFolders_.size() + pendingFiles_.size()));
    auto append = [&](const auto& paths, bool file) {
        for (const auto& path : paths) {
            if (result.size() >= limit)
                break;
            auto name = file ? FileNameStem(path) : FallbackFolderName(path);
            result.push_back({path, name.empty() ? path : name, {}, false, file});
        }
    };
    append(pendingFolders_, false);
    append(pendingFiles_, true);
    return true;
}

void FolderStackModel::OpenFolder(const std::wstring& path, bool forceNewWindow, bool isFile)
{
    std::wstring norm = NormalizeEntryPath(path, !isFile);
    if (norm.empty())
        return;
    {
        std::lock_guard g(mutex_);
        if (!isFile && !forceNewWindow && !openJobs_.empty() && !openJobs_.back().isFile &&
            !openJobs_.back().forceNewWindow && openJobs_.back().path == norm)
            return;
        if (!thread_.joinable())
            thread_ = std::thread(&FolderStackModel::Worker, this);
        openJobs_.push_back(OpenJob{std::move(norm), forceNewWindow, isFile});
    }
    cv_.notify_one();
}

void FolderStackModel::Worker()
{
    const StaComScope com;
    for (;;) {
        OpenJob openJob;
        bool hasOpen = false;
        std::vector<std::wstring> folders, files;
        int iconPx = 32;
        uint64_t gen = 0;
        {
            std::unique_lock g(mutex_);
            cv_.wait(g, [&] { return stop_ || !openJobs_.empty() || pendingGen_ != resolvedGen_; });
            if (stop_)
                break;
            if (!openJobs_.empty()) {
                openJob = std::move(openJobs_.front());
                openJobs_.pop_front();
                hasOpen = true;
            } else {
                folders = pendingFolders_;
                files = pendingFiles_;
                iconPx = pendingIconPx_;
                gen = pendingGen_;
            }
        }
        if (hasOpen) {
            if (openJob.isFile) {
                OpenFile(openJob.path);
                continue;
            }
            if (openJob.forceNewWindow || !OpenLocalDirectory(openJob.path))
                LaunchExplorer(openJob.path);
            continue;
        }
        ResolveBatch(folders, files, iconPx, gen);
    }
}

void FolderStackModel::ResolveBatch(const std::vector<std::wstring>& folders, const std::vector<std::wstring>& files, int iconPx, uint64_t gen)
{
    std::vector<StackFolder> resolved;
    resolved.reserve(folders.size() + files.size());
    auto append = [&](const std::vector<std::wstring>& paths, bool isFile) {
        for (const std::wstring& path : paths) {
            {
                std::lock_guard g(mutex_);
                if (stop_ || pendingGen_ != gen || !openJobs_.empty())
                    return false;
            }
            resolved.push_back(ResolveEntry(path, iconPx, isFile));
        }
        return true;
    };
    if (!append(folders, false) || !append(files, true))
        return;
    HWND notify = nullptr;
    UINT msg = 0;
    {
        std::lock_guard g(mutex_);
        if (stop_ || pendingGen_ != gen)
            return;
        snapshot_ = std::move(resolved);
        resolvedGen_ = gen;
        notify = notify_;
        msg = msg_;
    }
    if (notify)
        PostMessageW(notify, msg, 0, 0);
}

} // namespace jinc

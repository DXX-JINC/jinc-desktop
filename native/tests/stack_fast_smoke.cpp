#include "shell/folder_stacks.h"
#include <chrono>
#include <cstdio>
using namespace jinc;
int main()
{
    FolderStackModel model(nullptr,0);
    for (int i=0;i<100;i++) {
        const auto path = L"\\\\example.invalid\\share\\folder" + std::to_wstring(i);
        model.SetFolders({path, path}, {},96);
        auto first = model.SnapshotForOpen();
        if (first.size()!=1 || first[0].isFile || first[0].path!=path || first[0].name.empty()) return 1;
    }
    model.SetFolders({L"C:\\",L"D:\\"},{L"\\\\example.invalid\\share\\note.txt"},96);
    auto list = model.SnapshotForOpen();
    if (list.size()!=3 || !list[2].isFile || list[0].path!=L"C:\\") return 2;
    FolderStackModel::View view;
    std::vector<StackFolder> items;
    if (!model.ReadView(view, 1, items) || items.size()!=2) return 5;
    if (model.ReadView(view, 1, items) && !view.resolved) return 6;
    if (view.resolved && model.ReadView(view, 1, items)) return 7;
    if (!model.ReadView(view, 3, items) || items.size()!=3) return 8;
    model.SetFolders({}, {},96);
    if (!model.ReadView(view, 3, items) || !items.empty()) return 9;
    if (!model.SnapshotForOpen().empty()) return 3;
    if (FormatExplorerFolderArg(L"D:\\Folder Name") != L"\"D:\\Folder Name\"") return 4;
    puts("PASS immediate stack snapshot, 100 replacements, dedupe, mixed entries, clearing, quoting");
}
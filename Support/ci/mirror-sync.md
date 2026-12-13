# 公开镜像同步（GameMate → GameMate-CI）

自动构建只保留 GitHub Actions（`.github/workflows/ios-ipa.yml`，监听 `main` push）。
Codemagic 里的 `ios-ipa` 已改成**仅手动运行**，不再监听 push。

需要让外部工具（例如 Codemagic、只读的公开构建页）看到代码时，用下面的流程把
`origin/main` 同步到公开镜像 `winbot001/GameMate-CI` 的 `main`。镜像只保留**一个
脱敏单提交**，不带私有仓库的历史、作者邮箱或任何临时文件。

## 前置检查

- 确认当前仓库里没有把 Key 写进文件（Key 应只存在于 Keychain / Codemagic 环境变量）：

  ```sh
  git grep -nE 'sk-[A-Za-z0-9]{16,}|tvly-[A-Za-z0-9]{16,}' origin/main -- . ':!*.md' || true
  ```

- 确认 `GameMate.xcodeproj/project.pbxproj` 等生成物是已提交的预期版本。

## 同步步骤

以下命令在仓库根目录执行；把 `origin` 指向私有主仓库，`mirror` 指向公开镜像。

```sh
# 1) 取最新的私有 main，只读它的 tree，不切分支、不改工作区
git fetch origin main
tree=$(git rev-parse origin/main^{tree})

# 2) 用一个固定的机器人身份生成「无父提交」的单提交
#    —— 这就是脱敏：不带原仓库的 commit history / 作者信息 / 中间提交
export GIT_AUTHOR_NAME="GameMate CI"
export GIT_AUTHOR_EMAIL="ci@users.noreply.github.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME"
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
short=$(git rev-parse --short origin/main)
commit=$(git commit-tree "$tree" -m "sync: $short")

# 3) 推到公开镜像的 main（镜像历史始终只有这一条）
git push --force mirror "$commit:refs/heads/main"
```

## 如果 tree 里还有不该公开的文件

不要直接改 `origin/main`。先把 tree 签出到临时目录，删掉敏感文件后重新生成 tree，
再做第 2–3 步：

```sh
tmp=$(mktemp -d)
git archive origin/main | tar -x -C "$tmp"
# 例：rm -rf "$tmp/内部资料"
tree=$(git -C "$tmp" init -q && git -C "$tmp" add -A && git -C "$tmp" write-tree)
```

> `git write-tree` 依赖临时目录里的 `.git/index`；如果只想按修改后的 tree 生成提交，
> 也可以在那个临时仓库里直接 `git commit` 后用 `git rev-parse HEAD^{tree}` 取 tree。

## 验收

- `git ls-remote mirror refs/heads/main` 返回的 SHA 等于上面的 `$commit`。
- 镜像页面只看到一条 `sync: <short>`，没有私有仓库的历史。
- GitHub Actions 仍然只在私有仓库的 `main` push 上自动跑；Codemagic 需要手动点运行。
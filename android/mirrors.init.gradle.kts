// 仅本项目构建使用：给 Flutter 的 included build 也加上国内 Maven 镜像。
// 用法：gradlew assembleDebug --init-script mirrors.init.gradle.kts
// 不写入 ~/.gradle，不影响其他项目。

val mirrors = listOf(
    "https://maven.aliyun.com/repository/public",
    "https://maven.aliyun.com/repository/central",
    "https://maven.aliyun.com/repository/google",
    "https://maven.aliyun.com/repository/gradle-plugin",
)

settingsEvaluated {
    pluginManagement.repositories {
        mirrors.forEach { mirror -> maven { url = uri(mirror) } }
    }
    dependencyResolutionManagement.repositories {
        mirrors.forEach { mirror -> maven { url = uri(mirror) } }
    }
}

// 构建脚本自身的 classpath（AGP 等）走 buildscript 仓库，需要单独加。
allprojects {
    buildscript {
        repositories {
            mirrors.forEach { mirror -> maven { url = uri(mirror) } }
        }
    }
}
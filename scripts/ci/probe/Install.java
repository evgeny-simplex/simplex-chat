import java.io.File;
import java.io.IOException;
import java.nio.file.FileVisitResult;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.List;

public class Install {
  static long t0 = System.currentTimeMillis();

  static void log(String s) {
    System.out.println("PROBE +" + (System.currentTimeMillis() - t0) + "ms " + s);
  }

  static String read(java.io.InputStream in) throws Exception {
    return new String(in.readAllBytes());
  }

  static Process exec(String... command) throws Exception {
    log("start " + String.join(" ", command));
    Process p = Runtime.getRuntime().exec(command).onExit().join();
    log("exit " + p.exitValue());
    return p;
  }

  static void delete(File dir) throws IOException {
    if (!dir.exists()) return;
    Files.walkFileTree(dir.toPath(), new SimpleFileVisitor<Path>() {
      public FileVisitResult visitFile(Path f, BasicFileAttributes a) throws IOException { Files.delete(f); return FileVisitResult.CONTINUE; }
      public FileVisitResult postVisitDirectory(Path d, IOException e) throws IOException { Files.delete(d); return FileVisitResult.CONTINUE; }
    });
  }

  static String mount(File file) throws Exception {
    Process process = exec("hdiutil", "mount", file.getAbsolutePath());
    List<String> lines = process.inputReader().lines().toList();
    String last = lines.isEmpty() ? null : lines.get(lines.size() - 1);
    String lastLine = last == null ? null : last.substring(last.lastIndexOf('\t') + 1);
    log("mount lines " + lines + ", volume [" + lastLine + "]");
    return process.exitValue() == 0 && lastLine != null && lastLine.toLowerCase().contains("/volumes/") ? lastLine : null;
  }

  public static void main(String[] args) throws Exception {
    log("java.home " + System.getProperty("java.home"));
    File file = new File(args[1]);
    if (args[0].equals("current")) current(file); else fixed(file);
  }

  static void current(File file) throws Exception {
    String volume = "/Volumes/SimpleX";
    try {
      String v = mount(file);
      if (v == null) { log("RESULT: Error starting installation"); return; }
      volume = v;
      log("rename SimpleX.app -> SimpleX-old.app: " + new File("/Applications/SimpleX.app").renameTo(new File("/Applications/SimpleX-old.app")));
      Process process2 = exec("cp", "-R", volume + "/SimpleX.app", "/Applications");
      log(process2.exitValue() == 0 ? "RESULT: alert \"Please restart the app.\"" : "RESULT: Error copying the app");
    } finally {
      try {
        exec("hdiutil", "unmount", volume);
      } finally {
        if (!new File("/Applications/SimpleX.app").exists()) {
          log("restore SimpleX-old.app: " + new File("/Applications/SimpleX-old.app").renameTo(new File("/Applications/SimpleX.app")));
        } else {
          exec("rm", "-rf", "/Applications/SimpleX-old.app");
        }
      }
    }
  }

  static void fixed(File file) throws Exception {
    String volume = "/Volumes/SimpleX";
    File app = new File("/Applications/SimpleX.app");
    File newApp = new File("/Applications/SimpleX-new.app");
    File oldApp = new File("/Applications/SimpleX-old.app");
    boolean copiedSuccessfully = false;
    try {
      String v = mount(file);
      if (v == null) { log("RESULT: Error starting installation"); return; }
      volume = v;
      delete(newApp);
      copiedSuccessfully = exec("cp", "-R", volume + "/SimpleX.app", newApp.getPath()).exitValue() == 0;
      if (!copiedSuccessfully) log("RESULT: Error copying the app");
    } finally {
      exec("hdiutil", "unmount", volume);
    }
    if (copiedSuccessfully) {
      delete(oldApp);
      log("rename SimpleX.app -> SimpleX-old.app: " + app.renameTo(oldApp));
      if (newApp.renameTo(app)) {
        log("RESULT: alert \"Please restart the app.\"");
        delete(oldApp);
      } else {
        log("RESULT: Error replacing the app, restore: " + oldApp.renameTo(app));
      }
    }
    delete(newApp);
  }
}

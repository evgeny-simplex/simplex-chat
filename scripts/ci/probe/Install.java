import java.io.File;
import java.util.List;

public class Install {
  static long t0 = System.currentTimeMillis();

  static void log(String s) {
    System.out.println("PROBE +" + (System.currentTimeMillis() - t0) + "ms " + s);
  }

  static String read(java.io.InputStream in) throws Exception {
    return new String(in.readAllBytes());
  }

  public static void main(String[] args) throws Exception {
    File file = new File(args[0]);
    String volume = "/Volumes/SimpleX";
    try {
      log("hdiutil mount " + file.getAbsolutePath());
      Process process = Runtime.getRuntime().exec("hdiutil mount " + file.getAbsolutePath()).onExit().join();
      boolean startedInstallation = process.exitValue() == 0;
      List<String> lines = process.inputReader().lines().toList();
      String last = lines.isEmpty() ? null : lines.get(lines.size() - 1);
      String lastLine = last == null ? null : last.substring(last.lastIndexOf('\t') + 1);
      log("mount exit " + process.exitValue() + ", lines " + lines + ", last line [" + lastLine + "], stderr [" + read(process.getErrorStream()) + "]");
      if (!startedInstallation || lastLine == null || !lastLine.toLowerCase().contains("/volumes/")) {
        log("RESULT: Error starting installation, the app opens the download folder");
        return;
      }
      volume = lastLine;
      boolean renamed = new File("/Applications/SimpleX.app").renameTo(new File("/Applications/SimpleX-old.app"));
      log("rename /Applications/SimpleX.app -> SimpleX-old.app: " + renamed);
      Process process2 = Runtime.getRuntime().exec(new String[] {"cp", "-R", volume + "/SimpleX.app", "/Applications"}).onExit().join();
      log("cp exit " + process2.exitValue() + ", stdout [" + read(process2.getInputStream()) + "], stderr [" + read(process2.getErrorStream()) + "]");
      log(process2.exitValue() == 0 ? "RESULT: alert \"Please restart the app.\"" : "RESULT: Error copying the app, the app opens the download folder");
    } finally {
      Process unmount = Runtime.getRuntime().exec(new String[] {"hdiutil", "unmount", volume}).onExit().join();
      log("unmount " + volume + " exit " + unmount.exitValue() + " [" + read(unmount.getErrorStream()) + "]");
      if (!new File("/Applications/SimpleX.app").exists()) {
        log("restore SimpleX-old.app: " + new File("/Applications/SimpleX-old.app").renameTo(new File("/Applications/SimpleX.app")));
      } else {
        log("rm -rf SimpleX-old.app exit " + Runtime.getRuntime().exec("rm -rf /Applications/SimpleX-old.app").onExit().join().exitValue());
      }
    }
  }
}

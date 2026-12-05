///|
extern "js" fn read_file(path : String, receive : (Bytes) -> Unit) -> String =
  #| (path, receive) => {
  #|   try {
  #|     receive(new Uint8Array(process.getBuiltinModule('fs').readFileSync(path)));
  #|     return '';
  #|   } catch (err) { return err.message; }
  #| }

///|
fn load(path : String) -> Bytes raise {
  let mut data : Bytes = b""
  let error = read_file(path, fn(value) { data = value })
  guard error.is_empty() else { fail(error) }
  data
}

///|
extern "js" fn publish_file(
  input : String,
  output : String,
  data : Bytes,
  replace : Bool,
) -> String =
  #| (input, output, data, replace) => {
  #|   const fs = process.getBuiltinModule('fs');
  #|   const path = process.getBuiltinModule('path');
  #|   let stage, temp;
  #|   try {
  #|     const source = fs.statSync(input, {bigint: true});
  #|     const destination = fs.statSync(output, {bigint: true, throwIfNoEntry: false});
  #|     if (destination && source.dev === destination.dev && source.ino === destination.ino)
  #|       throw new Error('input and output refer to the same file');
  #|     if (destination && !replace) throw new Error('output exists (use --force): ' + output);
  #|     stage = fs.mkdtempSync(path.join(path.dirname(output), '.moonvtu-'));
  #|     temp = path.join(stage, 'output');
  #|     fs.writeFileSync(temp, data, {flag: 'wx'});
  #|     if (replace) {
  #|       fs.renameSync(temp, output);
  #|     } else {
  #|       try { fs.linkSync(temp, output); }
  #|       catch (err) {
  #|         if (!['EPERM','ENOTSUP','EOPNOTSUPP','ENOSYS'].includes(err.code)) throw err;
  #|         fs.copyFileSync(temp, output, fs.constants.COPYFILE_EXCL);
  #|       }
  #|     }
  #|     return '';
  #|   } catch (err) { return err.message; }
  #|   finally {
  #|     if (temp) fs.rmSync(temp, {force: true});
  #|     if (stage) fs.rmdirSync(stage);
  #|   }
  #| }

///|
extern "js" fn command_error(message : String) -> Unit =
  #| msg => { process.stderr.write('moonvtu: ' + msg + '\n'); process.exitCode = 2; }

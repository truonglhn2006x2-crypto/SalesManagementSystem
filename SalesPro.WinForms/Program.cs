using System.Text.Json;
namespace SalesPro.WinForms;
internal static class Program {
 [STAThread] static void Main() { ApplicationConfiguration.Initialize(); try { var config=JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"appsettings.json"))); var db=new Database(config.RootElement.GetProperty("ConnectionString").GetString()!); while(true) { using var login=new LoginForm(db); if(login.ShowDialog()!=DialogResult.OK) break; using var main=new MainForm(db,login.Actor,login.FullName,login.Roles); Application.Run(main); if(!main.LoggedOut) break; } } catch(Exception ex){MessageBox.Show(ex.Message,"Startup error");} }
}
namespace SalesPro.WinForms;
public partial class LoginForm : Form {
 private Database? db; public int Actor {get;private set;} public string FullName {get;private set;}=""; public string Roles {get;private set;}="";
 public LoginForm(){InitializeComponent();} public LoginForm(Database db):this(){this.db=db;}
 private async void SignIn_Click(object? sender,EventArgs e){if(db==null)return;signIn.Enabled=false;try{var r=(await db.Query("dbo.usp_User_Login",new(){{"Username",username.Text.Trim()},{"Password",password.Text}},true)).FirstOrDefault();if(r==null||Convert.ToInt32(r["ResultCode"])!=1){MessageBox.Show("Invalid credentials or inactive account.");return;} Actor=Convert.ToInt32(r["UserID"]); FullName=Convert.ToString(r["FullName"])??"";Roles=Convert.ToString(r["RoleNames"])??"";DialogResult=DialogResult.OK;}catch(Exception ex){MessageBox.Show("Database connection or login failed: "+ex.Message);}finally{signIn.Enabled=true;}}
}